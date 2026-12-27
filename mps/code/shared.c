/* shared.c: COLLECTING WHILE THE MUTATOR RUNS
 *
 * This file is local to Emacs, and not part of the MPS.
 *
 * .intro: The MPS does its work in the mutator's thread, and stops all
 * other threads while it has a protected segment open.  Here, a thread
 * of its own scans segments while the mutator runs.
 *
 * .alias: This is possible because the collector accesses the memory of
 * AMC and AMCZ pools at a second address (see .alias in <code/vmix.c>),
 * so that the protection of a segment never has to be lifted for the
 * collector.  Everything else about the shield is unchanged: a mutator
 * that touches a grey segment faults, and the fault is handled under the
 * arena lock, by scanning the segment.  The mutator never sees a white
 * reference, so it does not matter when, or in which thread, a segment
 * is scanned.
 *
 * .lock: The thread holds the arena lock while it scans one segment, and
 * lets others go first.  So a mutator that needs a new buffer waits for
 * at most one segment.
 *
 * .sync: Some objects refer to memory outside the MPS, or contain
 * pointers to themselves.  For these, the client's scan method returns
 * MPS_RES_UNIMPL if mps_ss_alias is not 0.  The segment is then marked
 * syncOnly, and scanned as usual: in the mutator's thread, and with
 * other threads stopped.
 *
 * .division: The mutator's thread starts a trace and does the flip, which
 * includes scanning the roots.  Then this thread scans all exact grey
 * segments.  The rest, that is segments that are syncOnly or in other
 * pools, weak references, and reclaiming, is done in the mutator's
 * thread as usual.  See SharedPoll.
 *
 * .hide: macOS counts a page once per mapping that has touched it, so the
 * process seems to use up to twice the memory.  Changing the protection
 * drops the pages from the second mapping (they are mapped again on the
 * next access).  The thread does that after a trace, at most once per
 * second.
 *
 * .assist: If the mutator allocates much before this thread is done, it
 * helps, so that the heap does not grow without limit.
 */

#include "mpm.h"

SRCID(shared, "$Id$");

Bool SharedEnabled = FALSE;
SharedStatsStruct SharedStats;

#if defined(MPS_OS_XC)

#include <mach/mach.h>
#include <mach/semaphore.h>
#include <pthread.h>
#include <signal.h>
#include <sys/mman.h>

/* The system header hides this, because of _POSIX_C_SOURCE. */
extern int pthread_setname_np(const char *);

static semaphore_t sharedSemaphore;
static pthread_t sharedPthread;

/* How much the mutator may allocate before it has to help. */
#define SharedSLACK (64.0 * 1024 * 1024)

/* How much spare memory to keep: between collections, as a part of the
   committed memory, and when idle. And how much to release in one step. */
#define SharedSPARE 0.3
#define SharedSPAREIDLE ((Size)16 * 1024 * 1024)
#define SharedPURGE ((Size)4 * 1024 * 1024)


/* sharedKick -- tell the thread that there is work */

static void sharedKick(Arena arena)
{
  if (arena->sharedDone) {
    kern_return_t kr;
    arena->sharedDone = FALSE;
    kr = semaphore_signal(sharedSemaphore);
    AVER(kr == KERN_SUCCESS);
  }
}


/* sharedHide -- see .hide */

static void sharedHide(Arena arena)
{
  Ring node, next;

  arena->sharedHide = FALSE;
  RING_FOR(node, ArenaChunkRing(arena), next) {
    Chunk chunk = RING_ELT(Chunk, arenaRing, node);
    if (chunk->alias != 0) {
      void *base = (void *)AddrAdd(chunk->base, chunk->alias);
      size_t size = (size_t)AddrOffset(chunk->base, chunk->limit);
      int r = mprotect(base, size, PROT_NONE);
      AVER(r == 0);
      r = mprotect(base, size, PROT_READ | PROT_WRITE);
      AVER(r == 0);
    }
  }
}


/* sharedPurge -- return spare memory to the system
 *
 * Spare memory makes collections faster, but it's of no use while there
 * are none.  Do this in small steps, so that the mutator doesn't have to
 * wait.  ArenaSpare should be larger than SharedSPARE, because VMFree
 * releases memory in the mutator's thread when there is more than that.
 */

static void sharedPurge(Arena arena, Bool idle)
{
  Bool more;

  do {
    Clock start;
    ArenaEnter(arena);
    start = ClockNow();
    more = arena->busyTraces == TraceSetEMPTY
      && ((double)ArenaSpareCommitted(arena)
          > (idle ? (double)SharedSPAREIDLE
             : SharedSPARE * (double)ArenaCommitted(arena)))
      && Method(Arena, arena, purgeSpare)(arena, SharedPURGE) > 0;
    SHARED_COUNT(purge, start);
    ArenaLeave(arena);
    LockYield(ArenaGlobals(arena)->lock);
  } while (more);
}


/* sharedThread -- the main function of the thread */

ATTRIBUTE_NORETURN
static void *sharedThread(void *p)
{
  Arena arena = p;

  (void)pthread_setname_np("MPS collector");
  for (;;) {
    Bool more, hide = FALSE;
    kern_return_t kr;

    do {
      ArenaEnter(arena);
      more = TraceSharedWork(arena);
      if (!more) {
        arena->sharedDone = TRUE;
        hide = arena->sharedHide;
      }
      ArenaLeave(arena);
      LockYield(ArenaGlobals(arena)->lock);
    } while (more);

    if (hide) {
      static const mach_timespec_t second = { 1, 0 };
      sharedPurge(arena, FALSE);
      kr = semaphore_timedwait(sharedSemaphore, second);
      if (kr == KERN_OPERATION_TIMED_OUT) {
        ArenaEnter(arena);
        if (arena->busyTraces == TraceSetEMPTY)
          sharedHide(arena);
        ArenaLeave(arena);
        sharedPurge(arena, TRUE);
      }
    } else
      kr = semaphore_wait(sharedSemaphore);
    AVER(kr == KERN_SUCCESS || kr == KERN_ABORTED
         || kr == KERN_OPERATION_TIMED_OUT);
  }
}


/* SharedStart -- create the thread */

Res SharedStart(Arena arena)
{
  pthread_attr_t attr;
  pthread_t thread;
  sigset_t all, old;
  int e;

  AVERT(Arena, arena);
  if (!SharedEnabled || arena->sharedRunning)
    return ResFAIL;

  if (semaphore_create(mach_task_self(), &sharedSemaphore, SYNC_POLICY_FIFO, 0)
      != KERN_SUCCESS)
    return ResRESOURCE;

  /* The client's signal handlers must not run in this thread.  But if
     signals that tell about an error in this thread were blocked, it
     would hang. */
  (void)sigfillset(&all);
  (void)sigdelset(&all, SIGABRT);
  (void)sigdelset(&all, SIGBUS);
  (void)sigdelset(&all, SIGFPE);
  (void)sigdelset(&all, SIGILL);
  (void)sigdelset(&all, SIGSEGV);
  (void)sigdelset(&all, SIGSYS);
  (void)sigdelset(&all, SIGTRAP);
  (void)pthread_sigmask(SIG_SETMASK, &all, &old);
  (void)pthread_attr_init(&attr);
  (void)pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
  (void)pthread_attr_set_qos_class_np(&attr, QOS_CLASS_USER_INITIATED, 0);
  e = pthread_create(&thread, &attr, sharedThread, arena);
  (void)pthread_attr_destroy(&attr);
  (void)pthread_sigmask(SIG_SETMASK, &old, NULL);
  if (e != 0)
    return ResRESOURCE;
  sharedPthread = thread;

  arena->sharedDone = TRUE;
  arena->sharedRunning = TRUE;
  return ResOK;
}


/* SharedIsCurrent -- is this the thread? */

Bool SharedIsCurrent(Arena arena)
{
  return arena->sharedRunning && pthread_equal(pthread_self(), sharedPthread);
}


/* SharedPoll -- decide what the mutator's thread does in ArenaPoll
 *
 * Returns TRUE if there is nothing (more) to do for now.
 */

Bool SharedPoll(Arena arena, Clock start)
{
  Globals globals = ArenaGlobals(arena);
  double limit = ArenaPauseTime(arena) * (double)ClocksPerSec();

  if (!arena->sharedRunning || ArenaEmergency(arena)
      || arena->busyTraces == TraceSetEMPTY)
    return FALSE;

  if (!arena->sharedDone) {
    if (globals->fillMutatorSize - arena->sharedFill > SharedSLACK) {
      /* .assist */
      (void)TraceSharedWork(arena);
      (void)TraceSharedWork(arena);
    }
    return TRUE;
  }

  while (TraceSyncWork(arena))
    if ((double)(ClockNow() - start) >= limit)
      return TRUE;

  if (TraceSharedPending(arena)) {
    sharedKick(arena);
    return TRUE;
  }
  return FALSE;
}


/* SharedTraceStarted -- a trace has just been started in ArenaPoll */

Bool SharedTraceStarted(Arena arena)
{
  if (!arena->sharedRunning || ArenaEmergency(arena))
    return FALSE;
  arena->sharedFill = ArenaGlobals(arena)->fillMutatorSize;
  sharedKick(arena);
  return TRUE;
}


/* SharedTraceFinished -- a trace has just finished */

void SharedTraceFinished(Arena arena)
{
  if (arena->sharedRunning && !arena->sharedHide) {
    kern_return_t kr;
    arena->sharedHide = TRUE;
    kr = semaphore_signal(sharedSemaphore);
    AVER(kr == KERN_SUCCESS);
  }
}

#else /* not MPS_OS_XC */

Res SharedStart(Arena arena)
{
  UNUSED(arena);
  return ResUNIMPL;
}

Bool SharedIsCurrent(Arena arena)
{
  UNUSED(arena);
  return FALSE;
}

Bool SharedPoll(Arena arena, Clock start)
{
  UNUSED(arena);
  UNUSED(start);
  return FALSE;
}

Bool SharedTraceStarted(Arena arena)
{
  UNUSED(arena);
  return FALSE;
}

void SharedTraceFinished(Arena arena)
{
  UNUSED(arena);
}

#endif /* not MPS_OS_XC */
