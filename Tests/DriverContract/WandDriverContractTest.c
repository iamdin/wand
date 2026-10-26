// Driver callback contract. Links Driver/WandDriver.c with -DWAND_DRIVER_TEST.
// Shared memory is a per-process test name, never /dev.vibest.wand.audio, and this file does not
// open that segment. It does not install a driver or touch /Library/Audio.
#include "AudioRing.h"

#include <CoreAudio/AudioServerPlugIn.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#include <signal.h>

enum { kDevice = 2, kStream = 3 }; // kObjectID_Device / kObjectID_Stream_Input in WandDriver.c

void *Wand_Create(CFAllocatorRef allocator, CFUUIDRef type);
void Wand_TestSetSharedMemoryName(const char *name);
const char *Wand_TestSharedMemoryName(void);
UInt32 Wand_TestRealtimeMapViolations(void);
void Wand_TestHoldRetries(int hold);
void Wand_TestWaitRetriesHeld(int count);
void Wand_TestWaitStopPastUnlock(int count);
int Wand_TestStopPastUnlockCount(void);
UInt32 Wand_TestStalePublishAttempts(void);

static AudioServerPlugInDriverRef gDriver;
static char gName[32];
static atomic_int gStopHammer = 0;
static atomic_int gHammerCalls = 0;

static int fail(const char *message) {
    fprintf(stderr, "FAIL: %s\n", message);
    return 1;
}

static double TicksPerSecond(void) {
    struct mach_timebase_info tb;
    mach_timebase_info(&tb);
    return 1.0e9 * (double)tb.denom / (double)tb.numer;
}

static void SleepTicks(UInt64 ticks) {
    UInt64 start = mach_absolute_time();
    while (mach_absolute_time() - start < ticks) usleep(5000);
}

static OSStatus Zero(Float64 *sample, UInt64 *host, UInt64 *seed) {
    return (*gDriver)->GetZeroTimeStamp(gDriver, kDevice, 0, sample, host, seed);
}

static OSStatus ReadInput(Float32 *buf, UInt32 frames) {
    AudioServerPlugInIOCycleInfo cycle;
    memset(&cycle, 0, sizeof(cycle));
    return (*gDriver)->DoIOOperation(gDriver, kDevice, kStream, 0,
        kAudioServerPlugInIOOperationReadInput, frames, &cycle, buf, NULL);
}

static int WriteTone(WandAudioRing *ring, float value) {
    float samples[1920];
    for (int i = 0; i < 1920; i++) samples[i] = value;
    wand_ring_write(ring, samples, 1920);
    return 0;
}

static atomic_int gStopReturned = 0;

static void *Stopper(void *unused) {
    (void)unused;
    OSStatus status = (*gDriver)->StopIO(gDriver, kDevice, 0);
    atomic_store(&gStopReturned, status == 0 ? 1 : -1);
    return NULL;
}

static int WaitStopReturned(double seconds) {
    UInt64 start = mach_absolute_time();
    double ticks = TicksPerSecond() * seconds;
    while (atomic_load(&gStopReturned) == 0) {
        if ((double)(mach_absolute_time() - start) > ticks) return 0;
        usleep(1000);
    }
    return atomic_load(&gStopReturned) == 1;
}

static void *Hammer(void *unused) {
    (void)unused;
    Float32 buf[512];
    while (atomic_load_explicit(&gStopHammer, memory_order_acquire) == 0) {
        if (ReadInput(buf, 512) == 0) atomic_fetch_add_explicit(&gHammerCalls, 1, memory_order_relaxed);
    }
    return NULL;
}

static void Cleanup(void) {
    if (gName[0] != '\0' && strcmp(gName, WAND_SHM_NAME) != 0) shm_unlink(gName);
}

static void OnAlarm(int sig) {
    (void)sig;
    fprintf(stderr, "FAIL: timed out (StopIO/DoIO deadlock or retry thread did not wake)\n");
    Cleanup();
    _exit(1);
}

int main(void) {
    signal(SIGALRM, OnAlarm);
    atexit(Cleanup);
    alarm(12);

    int wrote = snprintf(gName, sizeof(gName), "/wdt-%d", (int)getpid());
    if (wrote < 6 || wrote >= 31) return fail("test shm name length");
    if (strcmp(gName, WAND_SHM_NAME) == 0) return fail("test shm name is the production segment");
    Wand_TestSetSharedMemoryName(gName);
    if (strcmp(Wand_TestSharedMemoryName(), gName) != 0) return fail("driver kept the production shm name");
    shm_unlink(gName);

    gDriver = Wand_Create(NULL, kAudioServerPlugInTypeUUID);
    if (gDriver == NULL) return fail("Wand_Create");
    AudioServerPlugInHostInterface hostInterface = {0};
    if ((*gDriver)->Initialize(gDriver, &hostInterface) != 0) return fail("Initialize");

    Float64 sample = 42;
    UInt64 host = 99;
    UInt64 seed = 7;
    if (Zero(&sample, &host, &seed) != kAudioHardwareNotRunningError) return fail("idle GetZeroTimeStamp status");
    if (sample != 42 || host != 99 || seed != 7) return fail("idle GetZeroTimeStamp wrote a timestamp");
    if (Zero(&sample, &host, &seed) != kAudioHardwareNotRunningError) return fail("second idle GetZeroTimeStamp");

    const double ticksPerSecond = TicksPerSecond();
    const UInt64 periodTicks = (UInt64)(ticksPerSecond * (16384.0 / 48000.0));
    if ((*gDriver)->StartIO(gDriver, kDevice, 0) != 0) return fail("StartIO");
    UInt64 now = mach_absolute_time();
    if (Zero(&sample, &host, &seed) != 0) return fail("running GetZeroTimeStamp");
    if (sample > 16384.0) return fail("first running stamp is not anchored at StartIO");
    if (host > now || now - host > ticksPerSecond) return fail("first stamp is not anchored at StartIO");

    SleepTicks((UInt64)(periodTicks * 2.5));
    Float64 caught = 0;
    UInt64 caughtHost = 0;
    now = mach_absolute_time();
    if (Zero(&caught, &caughtHost, &seed) != 0) return fail("catch-up GetZeroTimeStamp");
    if (caught - sample < 2.0 * 16384.0) return fail("one call did not catch up at least two periods");
    if (caught > 1000.0 * 16384.0) return fail("stamp jumped as if the anchor were still mach time 0");
    if (caughtHost > now || now - caughtHost > periodTicks * 2) return fail("caught-up host time is not the current period");
    Float64 again = 0;
    if (Zero(&again, &host, &seed) != 0) return fail("second catch-up call");
    if (again != caught && again != caught + 16384.0) return fail("immediate second call skipped more than one period");

    UInt64 stopStart = mach_absolute_time();
    if ((*gDriver)->StopIO(gDriver, kDevice, 0) != 0) return fail("StopIO");
    if (mach_absolute_time() - stopStart > ticksPerSecond * 0.75) return fail("StopIO waited out the ring retry sleep");
    if (Zero(&sample, &host, &seed) != kAudioHardwareNotRunningError) return fail("GetZeroTimeStamp after StopIO");

    if ((*gDriver)->StartIO(gDriver, kDevice, 0) != 0) return fail("nested StartIO 1");
    if ((*gDriver)->StartIO(gDriver, kDevice, 0) != 0) return fail("nested StartIO 2");
    if ((*gDriver)->StopIO(gDriver, kDevice, 0) != 0) return fail("nested StopIO 1");
    if (Zero(&sample, &host, &seed) != 0) return fail("still running after one of two clients stops");
    if ((*gDriver)->StopIO(gDriver, kDevice, 0) != 0) return fail("nested StopIO 2");
    if (Zero(&sample, &host, &seed) != kAudioHardwareNotRunningError) return fail("stopped after last client");

    // Helper absent: IO callbacks must not map, and must output silence.
    if ((*gDriver)->StartIO(gDriver, kDevice, 0) != 0) return fail("StartIO before helper");
    Float32 buf[256];
    for (int i = 0; i < 30; i++) {
        memset(buf, 0x7f, sizeof(buf));
        if (ReadInput(buf, 256) != 0) return fail("DoIO before helper");
        if (buf[0] != 0 || buf[255] != 0) return fail("silence before helper");
    }
    if (Wand_TestRealtimeMapViolations() != 0) return fail("DoIO mapped or unmapped the ring");
    int fd = shm_open(gName, O_RDONLY, 0);
    if (fd >= 0) {
        close(fd);
        return fail("test segment appeared before the helper");
    }

    WandAudioRing *writer = wand_ring_open_writer_named(gName);
    if (writer == NULL) return fail("late helper open");
    int heard = 0;
    for (int i = 0; i < 40 && !heard; i++) {
        WriteTone(writer, 0.25f);
        if (ReadInput(buf, 256) != 0) return fail("DoIO after late helper");
        if (buf[0] == 0.25f && buf[255] == 0.25f) heard = 1;
        else usleep(50000);
    }
    if (!heard) return fail("driver did not pick up a helper that started after StartIO");
    if (Wand_TestRealtimeMapViolations() != 0) return fail("late recovery mapped on the IO callback");
    for (int i = 0; i < 50; i++) {
        if (ReadInput(buf, 128) != 0) return fail("IO without StopIO");
    }
    if ((*gDriver)->StopIO(gDriver, kDevice, 0) != 0) return fail("StopIO after late helper");
    wand_ring_close(writer);
    shm_unlink(gName);

    writer = wand_ring_open_writer_named(gName);
    if (writer == NULL) return fail("race helper open");
    for (int pass = 0; pass < 30; pass++) {
        if ((*gDriver)->StartIO(gDriver, kDevice, 0) != 0) return fail("race StartIO");
        atomic_store_explicit(&gStopHammer, 0, memory_order_release);
        int callsBefore = atomic_load_explicit(&gHammerCalls, memory_order_relaxed);
        pthread_t hammer;
        if (pthread_create(&hammer, NULL, Hammer, NULL) != 0) return fail("hammer thread");
        while (atomic_load_explicit(&gHammerCalls, memory_order_relaxed) == callsBefore) usleep(200);
        if ((*gDriver)->StopIO(gDriver, kDevice, 0) != 0) return fail("race StopIO");
        atomic_store_explicit(&gStopHammer, 1, memory_order_release);
        pthread_join(hammer, NULL);
        memset(buf, 0x7f, sizeof(buf));
        if (ReadInput(buf, 256) != 0) return fail("DoIO after StopIO");
        if (buf[0] != 0 || buf[255] != 0) return fail("DoIO after StopIO read the unmapped ring");
    }
    if (Wand_TestRealtimeMapViolations() != 0) return fail("race mapped on the IO callback");
    // Replacing the segment must be visible. A leaked mapping would still see the old pages.
    wand_ring_close(writer);
    shm_unlink(gName);
    writer = wand_ring_open_writer_named(gName);
    if (writer == NULL) return fail("reopen helper");
    if ((*gDriver)->StartIO(gDriver, kDevice, 0) != 0) return fail("StartIO after segment replace");
    WriteTone(writer, 0.75f);
    if (ReadInput(buf, 256) != 0) return fail("DoIO after segment replace");
    if (buf[0] != 0.75f || buf[255] != 0.75f) return fail("StopIO kept the previous mapping");
    if ((*gDriver)->StopIO(gDriver, kDevice, 0) != 0) return fail("StopIO after segment replace");
    wand_ring_close(writer);
    shm_unlink(gName);

    // StopIO joins the retry worker after clearing gRingRetryStarted. A StartIO in that window
    // used to let the old worker adopt the new session and never exit.
    Wand_TestHoldRetries(1);
    if ((*gDriver)->StartIO(gDriver, kDevice, 0) != 0) return fail("barrier StartIO");
    Wand_TestWaitRetriesHeld(1);
    int stopsBefore = Wand_TestStopPastUnlockCount();
    atomic_store(&gStopReturned, 0);
    pthread_t stopper;
    if (pthread_create(&stopper, NULL, Stopper, NULL) != 0) return fail("stopper thread");
    Wand_TestWaitStopPastUnlock(stopsBefore + 1);
    if ((*gDriver)->StartIO(gDriver, kDevice, 0) != 0) return fail("restart while old StopIO is joining");
    Wand_TestWaitRetriesHeld(2);
    Wand_TestHoldRetries(0);
    if (!WaitStopReturned(1.0)) return fail("old StopIO did not finish after restart");
    pthread_join(stopper, NULL);
    UInt64 restartedStop = mach_absolute_time();
    if ((*gDriver)->StopIO(gDriver, kDevice, 0) != 0) return fail("stop restarted session");
    if (mach_absolute_time() - restartedStop > TicksPerSecond() * 0.75)
        return fail("restarted session StopIO waited out the retry sleep");
    if (Wand_TestRealtimeMapViolations() != 0) return fail("restart mapped on the IO callback");

    // Same overlap, but the helper appears while the old worker is still inside StopIO's join.
    // That worker must not publish the new segment; the new session still has to hear it.
    UInt32 staleBefore = Wand_TestStalePublishAttempts();
    Wand_TestHoldRetries(1);
    if ((*gDriver)->StartIO(gDriver, kDevice, 0) != 0) return fail("publish-race StartIO");
    Wand_TestWaitRetriesHeld(1);
    stopsBefore = Wand_TestStopPastUnlockCount();
    atomic_store(&gStopReturned, 0);
    if (pthread_create(&stopper, NULL, Stopper, NULL) != 0) return fail("publish-race stopper");
    Wand_TestWaitStopPastUnlock(stopsBefore + 1);
    if ((*gDriver)->StartIO(gDriver, kDevice, 0) != 0) return fail("publish-race restart");
    Wand_TestWaitRetriesHeld(2);
    writer = wand_ring_open_writer_named(gName);
    if (writer == NULL) return fail("helper during overlapped stop");
    WriteTone(writer, 0.25f);
    Wand_TestHoldRetries(0);
    if (!WaitStopReturned(1.0)) return fail("StopIO stuck while helper arrived");
    pthread_join(stopper, NULL);
    if (Wand_TestStalePublishAttempts() != staleBefore) return fail("old worker published into the new session");
    // Samples written before publish are skipped (the cursor starts at the write head).
    int heardLate = 0;
    for (int i = 0; i < 20 && !heardLate; i++) {
        WriteTone(writer, 0.25f);
        if (ReadInput(buf, 256) != 0) return fail("DoIO after overlapped restart");
        if (buf[0] == 0.25f && buf[255] == 0.25f) heardLate = 1;
        else usleep(20000);
    }
    if (!heardLate) return fail("new session did not hear the helper that arrived during restart");
    if (Wand_TestRealtimeMapViolations() != 0) return fail("overlapped restart mapped on the IO callback");
    restartedStop = mach_absolute_time();
    if ((*gDriver)->StopIO(gDriver, kDevice, 0) != 0) return fail("StopIO after helper arrived");
    if (mach_absolute_time() - restartedStop > TicksPerSecond() * 0.75)
        return fail("StopIO after a published ring did not reclaim it promptly");
    wand_ring_close(writer);
    shm_unlink(gName);
    writer = wand_ring_open_writer_named(gName);
    if (writer == NULL) return fail("reopen after overlapped stop");
    if ((*gDriver)->StartIO(gDriver, kDevice, 0) != 0) return fail("StartIO after overlapped reclaim");
    WriteTone(writer, 0.75f);
    if (ReadInput(buf, 256) != 0) return fail("DoIO after overlapped reclaim");
    if (buf[0] != 0.75f || buf[255] != 0.75f) return fail("stopped mapping was not reclaimed");
    if ((*gDriver)->StopIO(gDriver, kDevice, 0) != 0) return fail("final StopIO");
    wand_ring_close(writer);
    if (Wand_TestRealtimeMapViolations() != 0) return fail("reclaim path mapped on the IO callback");

    Cleanup();
    printf("wand driver contract ok\n");
    return 0;
}
