// Wand.driver — CoreAudio AudioServerPlugIn that publishes one input device, "Wand"
// (mono Float32, 48 kHz), fed from the WandAudioRing shared-memory ring written by wand-helper.
//
// Written from scratch against <CoreAudio/AudioServerPlugIn.h>. Three objects: plug-in, device,
// input stream. No controls. The device clock is the host clock; samples are pulled from the ring
// through a small jitter buffer so the helper's 20 ms Opus bursts come out as a steady stream.
// When the helper is not running (ring absent) or the remote is silent, the device delivers zeros.

#include <CoreAudio/AudioServerPlugIn.h>
#include <CoreFoundation/CoreFoundation.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <string.h>
#include <sys/mman.h>
#include <fcntl.h>
#include <time.h>
#include <unistd.h>

#include "AudioRing.h"

#pragma mark Constants

enum {
    kObjectID_PlugIn = kAudioObjectPlugInObject,
    kObjectID_Device = 2,
    kObjectID_Stream_Input = 3,
};

#define kDevice_UID            "Wand:Input"
#define kDevice_ModelUID       "Wand:Model:1"
#define kDevice_Name           "Wand"
#define kDevice_Manufacturer   "Vibest"
#define kPlugIn_BundleID       "dev.vibest.wand.driver"

static const UInt32 kDevice_SampleRate = WAND_SAMPLE_RATE;
static const UInt32 kDevice_Channels = 1;
// Frames between two zero time stamps. The HAL needs this to be a stable, largish period.
static const UInt32 kDevice_RingBufferFrames = 16384;
static const UInt32 kDevice_SafetyOffset = 64;
static const UInt32 kDevice_Latency = 0;

// Jitter buffer: start playing once this much audio is queued; drop back to it when too much is.
static const UInt64 kJitter_TargetFrames = 1920;   // 40 ms
static const UInt64 kJitter_MaxFrames = 7200;      // 150 ms

#pragma mark State

static pthread_mutex_t gStateMutex = PTHREAD_MUTEX_INITIALIZER;
static AudioServerPlugInHostRef gHost = NULL;
static UInt32 gRefCount = 0;

// IO state. Timeline, the ring pointer, and retry lifetime are guarded by gStateMutex.
// gReadFrame/gPlaying are used by the IO callback only while it holds that mutex.
static UInt64 gIOCount = 0;                 // StartIO nesting count
static Float64 gHostTicksPerFrame = 0.0;
static UInt64 gAnchorHostTime = 0;
static UInt64 gTimeStampCount = 0;
static pthread_cond_t gStateCond = PTHREAD_COND_INITIALIZER;
static pthread_t gRingRetryThread;
static Boolean gRingRetryStarted = false;
static UInt64 gIOGeneration = 0; // one id per 0→1 StartIO; a worker may outlive only its own

// Ring reader. Published only after mmap; unmapped only while no callback holds gStateMutex.
static WandAudioRing *gRing = NULL;
static UInt64 gReadFrame = 0;
static Boolean gPlaying = false;

#ifdef WAND_DRIVER_TEST
static const char *gShmName = WAND_SHM_NAME;
static _Thread_local int gInRealtimeIO = 0;
static UInt32 gRealtimeMapViolations = 0;

void Wand_TestSetSharedMemoryName(const char *name) {
    if (name != NULL && name[0] == '/' && strcmp(name, WAND_SHM_NAME) != 0) gShmName = name;
}

const char *Wand_TestSharedMemoryName(void) {
    return gShmName;
}

UInt32 Wand_TestRealtimeMapViolations(void) {
    return gRealtimeMapViolations;
}

// Parks a retry worker after it has observed a live session and dropped gStateMutex,
// so a test can StopIO and StartIO before that worker checks again.
static pthread_mutex_t gTestLock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t gTestCond = PTHREAD_COND_INITIALIZER;
static int gTestHoldRetries = 0;
static int gTestHeldRetries = 0;
static int gTestStopPastUnlock = 0;
static UInt32 gStalePublishAttempts = 0;

static void TestRetryBarrier(void) {
    pthread_mutex_lock(&gTestLock);
    if (gTestHoldRetries) {
        gTestHeldRetries++;
        pthread_cond_broadcast(&gTestCond);
        while (gTestHoldRetries) pthread_cond_wait(&gTestCond, &gTestLock);
    }
    pthread_mutex_unlock(&gTestLock);
}

static void TestNoteStopPastUnlock(void) {
    pthread_mutex_lock(&gTestLock);
    gTestStopPastUnlock++;
    pthread_cond_broadcast(&gTestCond);
    pthread_mutex_unlock(&gTestLock);
}

void Wand_TestHoldRetries(int hold) {
    pthread_mutex_lock(&gTestLock);
    gTestHoldRetries = hold ? 1 : 0;
    if (hold) gTestHeldRetries = 0;
    else pthread_cond_broadcast(&gTestCond);
    pthread_mutex_unlock(&gTestLock);
}

void Wand_TestWaitRetriesHeld(int count) {
    pthread_mutex_lock(&gTestLock);
    while (gTestHeldRetries < count) pthread_cond_wait(&gTestCond, &gTestLock);
    pthread_mutex_unlock(&gTestLock);
}

void Wand_TestWaitStopPastUnlock(int count) {
    pthread_mutex_lock(&gTestLock);
    while (gTestStopPastUnlock < count) pthread_cond_wait(&gTestCond, &gTestLock);
    pthread_mutex_unlock(&gTestLock);
}

int Wand_TestStopPastUnlockCount(void) {
    pthread_mutex_lock(&gTestLock);
    int count = gTestStopPastUnlock;
    pthread_mutex_unlock(&gTestLock);
    return count;
}

UInt32 Wand_TestStalePublishAttempts(void) {
    return gStalePublishAttempts;
}
#else
#define gShmName WAND_SHM_NAME
#endif

static void RingUnmap(WandAudioRing *ring) {
    if (ring == NULL) return;
#ifdef WAND_DRIVER_TEST
    if (gInRealtimeIO) gRealtimeMapViolations++;
#endif
    munmap(ring, sizeof(WandAudioRing));
}

// Caller must not be a real-time IO callback. shm_open/mmap can block.
static WandAudioRing *RingMap(void) {
#ifdef WAND_DRIVER_TEST
    if (gInRealtimeIO) gRealtimeMapViolations++;
#endif
    int fd = shm_open(gShmName, O_RDONLY, 0);
    if (fd < 0) return NULL;
    void *mem = mmap(NULL, sizeof(WandAudioRing), PROT_READ, MAP_SHARED, fd, 0);
    close(fd);
    if (mem == MAP_FAILED) return NULL;
    WandAudioRing *ring = mem;
    if (ring->magic != WAND_MAGIC || ring->version != WAND_VERSION || ring->capacity != WAND_RING_FRAMES) {
        munmap(mem, sizeof(WandAudioRing));
        return NULL;
    }
    return ring;
}

static void RingPublish(WandAudioRing *ring) {
    gRing = ring;
    gReadFrame = atomic_load_explicit(&ring->writeFrame, memory_order_acquire);
    gPlaying = false;
}

// True only for the session that created this worker. A later StartIO has a new id, so a
// worker still inside StopIO's join cannot publish into, or keep running as, that new session.
static Boolean RetryOwnsSession(UInt64 generation) {
    return generation == gIOGeneration && gIOCount > 0;
}

// Opens the ring off the IO thread until this session ends or the helper shows up.
static void *RingRetryMain(void *arg) {
    UInt64 generation = (UInt64)(uintptr_t)arg;
    for (;;) {
        pthread_mutex_lock(&gStateMutex);
        if (!RetryOwnsSession(generation) || gRing != NULL) {
            pthread_mutex_unlock(&gStateMutex);
            return NULL;
        }
        pthread_mutex_unlock(&gStateMutex);
#ifdef WAND_DRIVER_TEST
        TestRetryBarrier();
#endif
        WandAudioRing *mapped = RingMap();

        pthread_mutex_lock(&gStateMutex);
        if (!RetryOwnsSession(generation) || gRing != NULL) {
            pthread_mutex_unlock(&gStateMutex);
            RingUnmap(mapped);
            return NULL;
        }
        if (mapped != NULL) {
#ifdef WAND_DRIVER_TEST
            // Reached only if this worker's session is still current. A mismatch here means the
            // generation check above was dropped and this mapping belongs to a newer StartIO.
            if (generation != gIOGeneration) gStalePublishAttempts++;
#endif
            RingPublish(mapped);
            pthread_mutex_unlock(&gStateMutex);
            return NULL;
        }
        struct timespec wait;
        clock_gettime(CLOCK_REALTIME, &wait);
        wait.tv_sec += 1; // same order as the old 100-cycle retry; StopIO signals early
        pthread_cond_timedwait(&gStateCond, &gStateMutex, &wait);
        Boolean stop = !RetryOwnsSession(generation);
        pthread_mutex_unlock(&gStateMutex);
        if (stop) return NULL;
    }
}

// Fills `out` with `frames` mono Float32 samples from an already published ring, or zeros.
// Caller holds gStateMutex so StopIO cannot unmap `ring` mid-copy.
static void RingConsume(WandAudioRing *ring, Float32 *out, UInt32 frames) {
    memset(out, 0, frames * sizeof(Float32));
    const UInt64 written = atomic_load_explicit(&ring->writeFrame, memory_order_acquire);
    const UInt32 active = atomic_load_explicit(&ring->active, memory_order_acquire);

    if (gReadFrame > written) {           // helper restarted and reinitialised the ring
        gReadFrame = written;
        gPlaying = false;
    }
    UInt64 available = written - gReadFrame;
    if (available > WAND_RING_FRAMES - frames || available > kJitter_MaxFrames) {
        // Fell behind (or the helper bursted): jump to the freshest audio minus the target.
        gReadFrame = written - kJitter_TargetFrames;
        available = kJitter_TargetFrames;
    }
    if (!gPlaying) {
        if (available >= kJitter_TargetFrames) {
            gPlaying = true;
        } else {
            if (!active) gReadFrame = written;   // silence between utterances: drop stale frames
            return;
        }
    }
    UInt32 count = (UInt32)(available < frames ? available : frames);
    for (UInt32 i = 0; i < count; i++) out[i] = ring->samples[(gReadFrame + i) & WAND_RING_MASK];
    gReadFrame += count;
    if (count < frames) gPlaying = false;       // underrun: rebuffer before continuing
}

#pragma mark Helpers

static OSStatus CopyString(const char *text, UInt32 inDataSize, UInt32 *outDataSize, void *outData) {
    if (inDataSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
    *((CFStringRef *)outData) = CFStringCreateWithCString(NULL, text, kCFStringEncodingUTF8);
    *outDataSize = sizeof(CFStringRef);
    return 0;
}

static OSStatus CopyUInt32(UInt32 value, UInt32 inDataSize, UInt32 *outDataSize, void *outData) {
    if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
    *((UInt32 *)outData) = value;
    *outDataSize = sizeof(UInt32);
    return 0;
}

static OSStatus CopyFloat64(Float64 value, UInt32 inDataSize, UInt32 *outDataSize, void *outData) {
    if (inDataSize < sizeof(Float64)) return kAudioHardwareBadPropertySizeError;
    *((Float64 *)outData) = value;
    *outDataSize = sizeof(Float64);
    return 0;
}

static AudioStreamBasicDescription StreamFormat(void) {
    AudioStreamBasicDescription f = {0};
    f.mSampleRate = kDevice_SampleRate;
    f.mFormatID = kAudioFormatLinearPCM;
    f.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagsNativeEndian | kAudioFormatFlagIsPacked;
    f.mBytesPerPacket = sizeof(Float32) * kDevice_Channels;
    f.mFramesPerPacket = 1;
    f.mBytesPerFrame = sizeof(Float32) * kDevice_Channels;
    f.mChannelsPerFrame = kDevice_Channels;
    f.mBitsPerChannel = 32;
    return f;
}

#pragma mark COM plumbing

static AudioServerPlugInDriverInterface gInterface;
static AudioServerPlugInDriverInterface *gInterfacePtr = &gInterface;
static AudioServerPlugInDriverRef gDriverRef = &gInterfacePtr;

static HRESULT Wand_QueryInterface(void *inDriver, REFIID inUUID, LPVOID *outInterface) {
    if (inDriver != gDriverRef || outInterface == NULL) return E_POINTER;
    CFUUIDRef requested = CFUUIDCreateFromUUIDBytes(NULL, inUUID);
    Boolean ok = CFEqual(requested, IUnknownUUID) || CFEqual(requested, kAudioServerPlugInDriverInterfaceUUID);
    CFRelease(requested);
    if (!ok) return E_NOINTERFACE;
    pthread_mutex_lock(&gStateMutex);
    gRefCount++;
    pthread_mutex_unlock(&gStateMutex);
    *outInterface = gDriverRef;
    return S_OK;
}

static ULONG Wand_AddRef(void *inDriver) {
    if (inDriver != gDriverRef) return 0;
    pthread_mutex_lock(&gStateMutex);
    ULONG count = ++gRefCount;
    pthread_mutex_unlock(&gStateMutex);
    return count;
}

static ULONG Wand_Release(void *inDriver) {
    if (inDriver != gDriverRef) return 0;
    pthread_mutex_lock(&gStateMutex);
    if (gRefCount > 0) gRefCount--;
    ULONG count = gRefCount;
    pthread_mutex_unlock(&gStateMutex);
    return count;
}

#pragma mark Lifecycle

static OSStatus Wand_Initialize(AudioServerPlugInDriverRef inDriver, AudioServerPlugInHostRef inHost) {
    if (inDriver != gDriverRef) return kAudioHardwareBadObjectError;
    gHost = inHost;
    struct mach_timebase_info timebase;
    mach_timebase_info(&timebase);
    Float64 ticksPerSecond = 1.0e9 * (Float64)timebase.denom / (Float64)timebase.numer;
    gHostTicksPerFrame = ticksPerSecond / (Float64)kDevice_SampleRate;
    return 0;
}

static OSStatus Wand_CreateDevice(AudioServerPlugInDriverRef inDriver, CFDictionaryRef inDescription,
                                       const AudioServerPlugInClientInfo *inClientInfo, AudioObjectID *outDeviceObjectID) {
    (void)inDriver; (void)inDescription; (void)inClientInfo; (void)outDeviceObjectID;
    return kAudioHardwareUnsupportedOperationError;
}

static OSStatus Wand_DestroyDevice(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID) {
    (void)inDriver; (void)inDeviceObjectID;
    return kAudioHardwareUnsupportedOperationError;
}

static OSStatus Wand_AddDeviceClient(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID,
                                          const AudioServerPlugInClientInfo *inClientInfo) {
    (void)inDriver; (void)inDeviceObjectID; (void)inClientInfo;
    return 0;
}

static OSStatus Wand_RemoveDeviceClient(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID,
                                             const AudioServerPlugInClientInfo *inClientInfo) {
    (void)inDriver; (void)inDeviceObjectID; (void)inClientInfo;
    return 0;
}

static OSStatus Wand_PerformDeviceConfigurationChange(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID,
                                                           UInt64 inChangeAction, void *inChangeInfo) {
    (void)inDriver; (void)inDeviceObjectID; (void)inChangeAction; (void)inChangeInfo;
    return 0;
}

static OSStatus Wand_AbortDeviceConfigurationChange(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID,
                                                         UInt64 inChangeAction, void *inChangeInfo) {
    (void)inDriver; (void)inDeviceObjectID; (void)inChangeAction; (void)inChangeInfo;
    return 0;
}

#pragma mark Properties: plug-in

static Boolean PlugIn_HasProperty(const AudioObjectPropertyAddress *a) {
    switch (a->mSelector) {
    case kAudioObjectPropertyBaseClass:
    case kAudioObjectPropertyClass:
    case kAudioObjectPropertyOwner:
    case kAudioObjectPropertyManufacturer:
    case kAudioObjectPropertyOwnedObjects:
    case kAudioPlugInPropertyDeviceList:
    case kAudioPlugInPropertyTranslateUIDToDevice:
    case kAudioPlugInPropertyResourceBundle:
        return true;
    }
    return false;
}

static OSStatus PlugIn_GetPropertyDataSize(const AudioObjectPropertyAddress *a, UInt32 *outSize) {
    switch (a->mSelector) {
    case kAudioObjectPropertyBaseClass:
    case kAudioObjectPropertyClass: *outSize = sizeof(AudioClassID); return 0;
    case kAudioObjectPropertyOwner: *outSize = sizeof(AudioObjectID); return 0;
    case kAudioObjectPropertyManufacturer:
    case kAudioPlugInPropertyResourceBundle: *outSize = sizeof(CFStringRef); return 0;
    case kAudioObjectPropertyOwnedObjects:
    case kAudioPlugInPropertyDeviceList: *outSize = sizeof(AudioObjectID); return 0;
    case kAudioPlugInPropertyTranslateUIDToDevice: *outSize = sizeof(AudioObjectID); return 0;
    }
    return kAudioHardwareUnknownPropertyError;
}

static OSStatus PlugIn_GetPropertyData(const AudioObjectPropertyAddress *a, UInt32 inQualifierDataSize,
                                       const void *inQualifierData, UInt32 inDataSize, UInt32 *outDataSize, void *outData) {
    switch (a->mSelector) {
    case kAudioObjectPropertyBaseClass: return CopyUInt32(kAudioObjectClassID, inDataSize, outDataSize, outData);
    case kAudioObjectPropertyClass: return CopyUInt32(kAudioPlugInClassID, inDataSize, outDataSize, outData);
    case kAudioObjectPropertyOwner: return CopyUInt32(kAudioObjectUnknown, inDataSize, outDataSize, outData);
    case kAudioObjectPropertyManufacturer: return CopyString(kDevice_Manufacturer, inDataSize, outDataSize, outData);
    case kAudioPlugInPropertyResourceBundle: return CopyString("", inDataSize, outDataSize, outData);
    case kAudioObjectPropertyOwnedObjects:
    case kAudioPlugInPropertyDeviceList:
        if (inDataSize < sizeof(AudioObjectID)) { *outDataSize = 0; return 0; }
        *((AudioObjectID *)outData) = kObjectID_Device;
        *outDataSize = sizeof(AudioObjectID);
        return 0;
    case kAudioPlugInPropertyTranslateUIDToDevice: {
        if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
        if (inQualifierDataSize != sizeof(CFStringRef) || inQualifierData == NULL) return kAudioHardwareBadPropertySizeError;
        CFStringRef uid = *((const CFStringRef *)inQualifierData);
        Boolean match = uid != NULL && CFStringCompare(uid, CFSTR(kDevice_UID), 0) == kCFCompareEqualTo;
        *((AudioObjectID *)outData) = match ? kObjectID_Device : kAudioObjectUnknown;
        *outDataSize = sizeof(AudioObjectID);
        return 0;
    }
    }
    return kAudioHardwareUnknownPropertyError;
}

#pragma mark Properties: device

static Boolean Device_HasProperty(const AudioObjectPropertyAddress *a) {
    switch (a->mSelector) {
    case kAudioObjectPropertyBaseClass:
    case kAudioObjectPropertyClass:
    case kAudioObjectPropertyOwner:
    case kAudioObjectPropertyName:
    case kAudioObjectPropertyManufacturer:
    case kAudioObjectPropertyOwnedObjects:
    case kAudioDevicePropertyDeviceUID:
    case kAudioDevicePropertyModelUID:
    case kAudioDevicePropertyTransportType:
    case kAudioDevicePropertyRelatedDevices:
    case kAudioDevicePropertyClockDomain:
    case kAudioDevicePropertyDeviceIsAlive:
    case kAudioDevicePropertyDeviceIsRunning:
    case kAudioObjectPropertyControlList:
    case kAudioDevicePropertyNominalSampleRate:
    case kAudioDevicePropertyAvailableNominalSampleRates:
    case kAudioDevicePropertyIsHidden:
    case kAudioDevicePropertyZeroTimeStampPeriod:
        return true;
    case kAudioDevicePropertyDeviceCanBeDefaultDevice:
    case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
    case kAudioDevicePropertyLatency:
    case kAudioDevicePropertySafetyOffset:
    case kAudioDevicePropertyStreams:
    case kAudioDevicePropertyPreferredChannelsForStereo:
    case kAudioDevicePropertyPreferredChannelLayout:
        return a->mScope == kAudioObjectPropertyScopeInput || a->mScope == kAudioObjectPropertyScopeGlobal;
    }
    return false;
}

static OSStatus Device_GetPropertyDataSize(const AudioObjectPropertyAddress *a, UInt32 *outSize) {
    switch (a->mSelector) {
    case kAudioObjectPropertyBaseClass:
    case kAudioObjectPropertyClass: *outSize = sizeof(AudioClassID); return 0;
    case kAudioObjectPropertyOwner: *outSize = sizeof(AudioObjectID); return 0;
    case kAudioObjectPropertyName:
    case kAudioObjectPropertyManufacturer:
    case kAudioDevicePropertyDeviceUID:
    case kAudioDevicePropertyModelUID: *outSize = sizeof(CFStringRef); return 0;
    case kAudioObjectPropertyOwnedObjects:
    case kAudioDevicePropertyStreams:
        *outSize = (a->mScope == kAudioObjectPropertyScopeOutput) ? 0 : sizeof(AudioObjectID);
        return 0;
    case kAudioDevicePropertyTransportType:
    case kAudioDevicePropertyClockDomain:
    case kAudioDevicePropertyDeviceIsAlive:
    case kAudioDevicePropertyDeviceIsRunning:
    case kAudioDevicePropertyDeviceCanBeDefaultDevice:
    case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
    case kAudioDevicePropertyLatency:
    case kAudioDevicePropertySafetyOffset:
    case kAudioDevicePropertyIsHidden:
    case kAudioDevicePropertyZeroTimeStampPeriod: *outSize = sizeof(UInt32); return 0;
    case kAudioDevicePropertyRelatedDevices: *outSize = sizeof(AudioObjectID); return 0;
    case kAudioObjectPropertyControlList: *outSize = 0; return 0;
    case kAudioDevicePropertyNominalSampleRate: *outSize = sizeof(Float64); return 0;
    case kAudioDevicePropertyAvailableNominalSampleRates: *outSize = sizeof(AudioValueRange); return 0;
    case kAudioDevicePropertyPreferredChannelsForStereo: *outSize = 2 * sizeof(UInt32); return 0;
    case kAudioDevicePropertyPreferredChannelLayout:
        *outSize = offsetof(AudioChannelLayout, mChannelDescriptions) + kDevice_Channels * sizeof(AudioChannelDescription);
        return 0;
    }
    return kAudioHardwareUnknownPropertyError;
}

static OSStatus Device_GetPropertyData(const AudioObjectPropertyAddress *a, UInt32 inDataSize, UInt32 *outDataSize, void *outData) {
    switch (a->mSelector) {
    case kAudioObjectPropertyBaseClass: return CopyUInt32(kAudioObjectClassID, inDataSize, outDataSize, outData);
    case kAudioObjectPropertyClass: return CopyUInt32(kAudioDeviceClassID, inDataSize, outDataSize, outData);
    case kAudioObjectPropertyOwner: return CopyUInt32(kObjectID_PlugIn, inDataSize, outDataSize, outData);
    case kAudioObjectPropertyName: return CopyString(kDevice_Name, inDataSize, outDataSize, outData);
    case kAudioObjectPropertyManufacturer: return CopyString(kDevice_Manufacturer, inDataSize, outDataSize, outData);
    case kAudioDevicePropertyDeviceUID: return CopyString(kDevice_UID, inDataSize, outDataSize, outData);
    case kAudioDevicePropertyModelUID: return CopyString(kDevice_ModelUID, inDataSize, outDataSize, outData);
    case kAudioObjectPropertyOwnedObjects:
    case kAudioDevicePropertyStreams:
        if (a->mScope == kAudioObjectPropertyScopeOutput || inDataSize < sizeof(AudioObjectID)) { *outDataSize = 0; return 0; }
        *((AudioObjectID *)outData) = kObjectID_Stream_Input;
        *outDataSize = sizeof(AudioObjectID);
        return 0;
    case kAudioDevicePropertyTransportType:
        // The audio really arrives over Bluetooth from the remote. "Virtual" makes some hosts hide
        // the device under "other devices"; the newer BluetoothLE value shows as "Unknown" in
        // system tools, so the classic Bluetooth tag is reported.
        return CopyUInt32(kAudioDeviceTransportTypeBluetooth, inDataSize, outDataSize, outData);
    case kAudioDevicePropertyRelatedDevices:
        if (inDataSize < sizeof(AudioObjectID)) { *outDataSize = 0; return 0; }
        *((AudioObjectID *)outData) = kObjectID_Device;
        *outDataSize = sizeof(AudioObjectID);
        return 0;
    case kAudioDevicePropertyClockDomain: return CopyUInt32(0, inDataSize, outDataSize, outData);
    case kAudioDevicePropertyDeviceIsAlive: return CopyUInt32(1, inDataSize, outDataSize, outData);
    case kAudioDevicePropertyDeviceIsRunning: {
        pthread_mutex_lock(&gStateMutex);
        UInt32 running = gIOCount > 0;
        pthread_mutex_unlock(&gStateMutex);
        return CopyUInt32(running, inDataSize, outDataSize, outData);
    }
    case kAudioDevicePropertyDeviceCanBeDefaultDevice: return CopyUInt32(1, inDataSize, outDataSize, outData);
    case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice: return CopyUInt32(0, inDataSize, outDataSize, outData);
    case kAudioDevicePropertyLatency: return CopyUInt32(kDevice_Latency, inDataSize, outDataSize, outData);
    case kAudioDevicePropertySafetyOffset: return CopyUInt32(kDevice_SafetyOffset, inDataSize, outDataSize, outData);
    case kAudioDevicePropertyIsHidden: return CopyUInt32(0, inDataSize, outDataSize, outData);
    case kAudioDevicePropertyZeroTimeStampPeriod: return CopyUInt32(kDevice_RingBufferFrames, inDataSize, outDataSize, outData);
    case kAudioObjectPropertyControlList: *outDataSize = 0; return 0;
    case kAudioDevicePropertyNominalSampleRate: return CopyFloat64(kDevice_SampleRate, inDataSize, outDataSize, outData);
    case kAudioDevicePropertyAvailableNominalSampleRates: {
        if (inDataSize < sizeof(AudioValueRange)) { *outDataSize = 0; return 0; }
        AudioValueRange *range = outData;
        range->mMinimum = kDevice_SampleRate;
        range->mMaximum = kDevice_SampleRate;
        *outDataSize = sizeof(AudioValueRange);
        return 0;
    }
    case kAudioDevicePropertyPreferredChannelsForStereo: {
        if (inDataSize < 2 * sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
        UInt32 *channels = outData;
        channels[0] = 1;
        channels[1] = 1;
        *outDataSize = 2 * sizeof(UInt32);
        return 0;
    }
    case kAudioDevicePropertyPreferredChannelLayout: {
        UInt32 size = offsetof(AudioChannelLayout, mChannelDescriptions) + kDevice_Channels * sizeof(AudioChannelDescription);
        if (inDataSize < size) return kAudioHardwareBadPropertySizeError;
        AudioChannelLayout *layout = outData;
        memset(layout, 0, size);
        layout->mChannelLayoutTag = kAudioChannelLayoutTag_UseChannelDescriptions;
        layout->mNumberChannelDescriptions = kDevice_Channels;
        layout->mChannelDescriptions[0].mChannelLabel = kAudioChannelLabel_Mono;
        *outDataSize = size;
        return 0;
    }
    }
    return kAudioHardwareUnknownPropertyError;
}

#pragma mark Properties: stream

static Boolean Stream_HasProperty(const AudioObjectPropertyAddress *a) {
    switch (a->mSelector) {
    case kAudioObjectPropertyBaseClass:
    case kAudioObjectPropertyClass:
    case kAudioObjectPropertyOwner:
    case kAudioObjectPropertyOwnedObjects:
    case kAudioStreamPropertyIsActive:
    case kAudioStreamPropertyDirection:
    case kAudioStreamPropertyTerminalType:
    case kAudioStreamPropertyStartingChannel:
    case kAudioStreamPropertyLatency:
    case kAudioStreamPropertyVirtualFormat:
    case kAudioStreamPropertyPhysicalFormat:
    case kAudioStreamPropertyAvailableVirtualFormats:
    case kAudioStreamPropertyAvailablePhysicalFormats:
        return true;
    }
    return false;
}

static OSStatus Stream_GetPropertyDataSize(const AudioObjectPropertyAddress *a, UInt32 *outSize) {
    switch (a->mSelector) {
    case kAudioObjectPropertyBaseClass:
    case kAudioObjectPropertyClass: *outSize = sizeof(AudioClassID); return 0;
    case kAudioObjectPropertyOwner: *outSize = sizeof(AudioObjectID); return 0;
    case kAudioObjectPropertyOwnedObjects: *outSize = 0; return 0;
    case kAudioStreamPropertyIsActive:
    case kAudioStreamPropertyDirection:
    case kAudioStreamPropertyTerminalType:
    case kAudioStreamPropertyStartingChannel:
    case kAudioStreamPropertyLatency: *outSize = sizeof(UInt32); return 0;
    case kAudioStreamPropertyVirtualFormat:
    case kAudioStreamPropertyPhysicalFormat: *outSize = sizeof(AudioStreamBasicDescription); return 0;
    case kAudioStreamPropertyAvailableVirtualFormats:
    case kAudioStreamPropertyAvailablePhysicalFormats: *outSize = sizeof(AudioStreamRangedDescription); return 0;
    }
    return kAudioHardwareUnknownPropertyError;
}

static OSStatus Stream_GetPropertyData(const AudioObjectPropertyAddress *a, UInt32 inDataSize, UInt32 *outDataSize, void *outData) {
    switch (a->mSelector) {
    case kAudioObjectPropertyBaseClass: return CopyUInt32(kAudioObjectClassID, inDataSize, outDataSize, outData);
    case kAudioObjectPropertyClass: return CopyUInt32(kAudioStreamClassID, inDataSize, outDataSize, outData);
    case kAudioObjectPropertyOwner: return CopyUInt32(kObjectID_Device, inDataSize, outDataSize, outData);
    case kAudioObjectPropertyOwnedObjects: *outDataSize = 0; return 0;
    case kAudioStreamPropertyIsActive: return CopyUInt32(1, inDataSize, outDataSize, outData);
    case kAudioStreamPropertyDirection: return CopyUInt32(1 /* input */, inDataSize, outDataSize, outData);
    case kAudioStreamPropertyTerminalType: return CopyUInt32(kAudioStreamTerminalTypeMicrophone, inDataSize, outDataSize, outData);
    case kAudioStreamPropertyStartingChannel: return CopyUInt32(1, inDataSize, outDataSize, outData);
    case kAudioStreamPropertyLatency: return CopyUInt32(0, inDataSize, outDataSize, outData);
    case kAudioStreamPropertyVirtualFormat:
    case kAudioStreamPropertyPhysicalFormat:
        if (inDataSize < sizeof(AudioStreamBasicDescription)) return kAudioHardwareBadPropertySizeError;
        *((AudioStreamBasicDescription *)outData) = StreamFormat();
        *outDataSize = sizeof(AudioStreamBasicDescription);
        return 0;
    case kAudioStreamPropertyAvailableVirtualFormats:
    case kAudioStreamPropertyAvailablePhysicalFormats: {
        if (inDataSize < sizeof(AudioStreamRangedDescription)) { *outDataSize = 0; return 0; }
        AudioStreamRangedDescription *ranged = outData;
        ranged->mFormat = StreamFormat();
        ranged->mSampleRateRange.mMinimum = kDevice_SampleRate;
        ranged->mSampleRateRange.mMaximum = kDevice_SampleRate;
        *outDataSize = sizeof(AudioStreamRangedDescription);
        return 0;
    }
    }
    return kAudioHardwareUnknownPropertyError;
}

#pragma mark Property dispatch

static Boolean Wand_HasProperty(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientPID,
                                     const AudioObjectPropertyAddress *inAddress) {
    (void)inClientPID;
    if (inDriver != gDriverRef || inAddress == NULL) return false;
    switch (inObjectID) {
    case kObjectID_PlugIn: return PlugIn_HasProperty(inAddress);
    case kObjectID_Device: return Device_HasProperty(inAddress);
    case kObjectID_Stream_Input: return Stream_HasProperty(inAddress);
    }
    return false;
}

static OSStatus Wand_IsPropertySettable(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientPID,
                                             const AudioObjectPropertyAddress *inAddress, Boolean *outIsSettable) {
    if (!Wand_HasProperty(inDriver, inObjectID, inClientPID, inAddress)) return kAudioHardwareUnknownPropertyError;
    // Formats and the sample rate accept a "set" to their only value so that hosts which insist on
    // configuring the stream do not fail; nothing actually changes.
    switch (inAddress->mSelector) {
    case kAudioDevicePropertyNominalSampleRate:
    case kAudioStreamPropertyVirtualFormat:
    case kAudioStreamPropertyPhysicalFormat:
        *outIsSettable = true;
        break;
    default:
        *outIsSettable = false;
    }
    return 0;
}

static OSStatus Wand_GetPropertyDataSize(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientPID,
                                              const AudioObjectPropertyAddress *inAddress, UInt32 inQualifierDataSize,
                                              const void *inQualifierData, UInt32 *outDataSize) {
    (void)inClientPID; (void)inQualifierDataSize; (void)inQualifierData;
    if (inDriver != gDriverRef || inAddress == NULL || outDataSize == NULL) return kAudioHardwareIllegalOperationError;
    switch (inObjectID) {
    case kObjectID_PlugIn: return PlugIn_GetPropertyDataSize(inAddress, outDataSize);
    case kObjectID_Device: return Device_GetPropertyDataSize(inAddress, outDataSize);
    case kObjectID_Stream_Input: return Stream_GetPropertyDataSize(inAddress, outDataSize);
    }
    return kAudioHardwareBadObjectError;
}

static OSStatus Wand_GetPropertyData(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientPID,
                                          const AudioObjectPropertyAddress *inAddress, UInt32 inQualifierDataSize,
                                          const void *inQualifierData, UInt32 inDataSize, UInt32 *outDataSize, void *outData) {
    (void)inClientPID;
    if (inDriver != gDriverRef || inAddress == NULL || outDataSize == NULL || outData == NULL) return kAudioHardwareIllegalOperationError;
    switch (inObjectID) {
    case kObjectID_PlugIn:
        return PlugIn_GetPropertyData(inAddress, inQualifierDataSize, inQualifierData, inDataSize, outDataSize, outData);
    case kObjectID_Device: return Device_GetPropertyData(inAddress, inDataSize, outDataSize, outData);
    case kObjectID_Stream_Input: return Stream_GetPropertyData(inAddress, inDataSize, outDataSize, outData);
    }
    return kAudioHardwareBadObjectError;
}

static OSStatus Wand_SetPropertyData(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientPID,
                                          const AudioObjectPropertyAddress *inAddress, UInt32 inQualifierDataSize,
                                          const void *inQualifierData, UInt32 inDataSize, const void *inData) {
    (void)inQualifierDataSize; (void)inQualifierData;
    Boolean settable = false;
    OSStatus status = Wand_IsPropertySettable(inDriver, inObjectID, inClientPID, inAddress, &settable);
    if (status != 0) return status;
    if (!settable) return kAudioHardwareUnsupportedOperationError;
    switch (inAddress->mSelector) {
    case kAudioDevicePropertyNominalSampleRate:
        if (inDataSize != sizeof(Float64)) return kAudioHardwareBadPropertySizeError;
        return (*((const Float64 *)inData) == (Float64)kDevice_SampleRate) ? 0 : kAudioHardwareIllegalOperationError;
    case kAudioStreamPropertyVirtualFormat:
    case kAudioStreamPropertyPhysicalFormat: {
        if (inDataSize != sizeof(AudioStreamBasicDescription)) return kAudioHardwareBadPropertySizeError;
        const AudioStreamBasicDescription *f = inData;
        Boolean same = f->mSampleRate == (Float64)kDevice_SampleRate && f->mFormatID == kAudioFormatLinearPCM
            && f->mChannelsPerFrame == kDevice_Channels && f->mBitsPerChannel == 32
            && (f->mFormatFlags & kAudioFormatFlagIsFloat);
        return same ? 0 : kAudioHardwareIllegalOperationError;
    }
    }
    return kAudioHardwareUnsupportedOperationError;
}

#pragma mark IO

static OSStatus Wand_StartIO(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID) {
    (void)inClientID;
    if (inDriver != gDriverRef || inDeviceObjectID != kObjectID_Device) return kAudioHardwareBadObjectError;
    pthread_mutex_lock(&gStateMutex);
    if (gIOCount == UINT64_MAX) {
        pthread_mutex_unlock(&gStateMutex);
        return kAudioHardwareIllegalOperationError;
    }
    if (gIOCount == 0) {
        gAnchorHostTime = mach_absolute_time();
        gTimeStampCount = 0;
        gPlaying = false;
        gIOGeneration++;
        if (gRing == NULL) {
            WandAudioRing *mapped = RingMap();
            if (mapped != NULL) RingPublish(mapped);
        }
        gIOCount = 1;
        // Helper may not be up yet. Retry off this thread; IO callbacks must not mmap.
        if (gRing == NULL && !gRingRetryStarted) {
            void *generation = (void *)(uintptr_t)gIOGeneration;
            if (pthread_create(&gRingRetryThread, NULL, RingRetryMain, generation) == 0)
                gRingRetryStarted = true;
        }
    } else {
        gIOCount++;
    }
    pthread_mutex_unlock(&gStateMutex);
    return 0;
}

static OSStatus Wand_StopIO(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID) {
    (void)inClientID;
    if (inDriver != gDriverRef || inDeviceObjectID != kObjectID_Device) return kAudioHardwareBadObjectError;
    pthread_t retryThread;
    Boolean joinRetry = false;
    WandAudioRing *dead = NULL;
    pthread_mutex_lock(&gStateMutex);
    Boolean stopped = false;
    if (gIOCount > 0) {
        gIOCount--;
        stopped = gIOCount == 0;
    }
    if (stopped) {
        pthread_cond_signal(&gStateCond); // wake the retry thread before it waits out its second
        dead = gRing;
        gRing = NULL;
        gPlaying = false;
        if (gRingRetryStarted) {
            retryThread = gRingRetryThread;
            gRingRetryStarted = false;
            joinRetry = true;
        }
    }
    pthread_mutex_unlock(&gStateMutex);
#ifdef WAND_DRIVER_TEST
    if (joinRetry) TestNoteStopPastUnlock();
#endif
    // Last callback has dropped the mutex, so this mapping is no longer in a copy.
    RingUnmap(dead);
    if (joinRetry) pthread_join(retryThread, NULL);
    return 0;
}

static OSStatus Wand_GetZeroTimeStamp(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID,
                                           Float64 *outSampleTime, UInt64 *outHostTime, UInt64 *outSeed) {
    (void)inClientID;
    if (inDriver != gDriverRef || inDeviceObjectID != kObjectID_Device) return kAudioHardwareBadObjectError;
    pthread_mutex_lock(&gStateMutex);
    // No timeline until StartIO. A zero anchor is mach time 0, tens of thousands of seconds ago.
    if (gIOCount == 0) {
        pthread_mutex_unlock(&gStateMutex);
        return kAudioHardwareNotRunningError;
    }
    UInt64 now = mach_absolute_time();
    Float64 ticksPerPeriod = gHostTicksPerFrame * (Float64)kDevice_RingBufferFrames;
    // One call reports the period that contains `now`, not just the next period after the last call.
    if (ticksPerPeriod > 0.0 && now > gAnchorHostTime) {
        UInt64 periods = (UInt64)(((Float64)(now - gAnchorHostTime)) / ticksPerPeriod);
        if (periods > 0) {
            UInt64 periodHost = gAnchorHostTime + (UInt64)((Float64)periods * ticksPerPeriod);
            if (periodHost > now) periods--;
        }
        if (periods > gTimeStampCount) gTimeStampCount = periods;
    }
    *outSampleTime = (Float64)gTimeStampCount * (Float64)kDevice_RingBufferFrames;
    *outHostTime = gAnchorHostTime + (UInt64)((Float64)gTimeStampCount * ticksPerPeriod);
    *outSeed = 1;
    pthread_mutex_unlock(&gStateMutex);
    return 0;
}

static OSStatus Wand_WillDoIOOperation(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID,
                                            UInt32 inOperationID, Boolean *outWillDo, Boolean *outWillDoInPlace) {
    (void)inClientID;
    if (inDriver != gDriverRef || inDeviceObjectID != kObjectID_Device) return kAudioHardwareBadObjectError;
    *outWillDo = inOperationID == kAudioServerPlugInIOOperationReadInput;
    *outWillDoInPlace = true;
    return 0;
}

static OSStatus Wand_BeginIOOperation(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID,
                                           UInt32 inOperationID, UInt32 inIOBufferFrameSize,
                                           const AudioServerPlugInIOCycleInfo *inIOCycleInfo) {
    (void)inClientID; (void)inOperationID; (void)inIOBufferFrameSize; (void)inIOCycleInfo;
    if (inDriver != gDriverRef || inDeviceObjectID != kObjectID_Device) return kAudioHardwareBadObjectError;
    return 0;
}

static OSStatus Wand_DoIOOperation(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, AudioObjectID inStreamObjectID,
                                        UInt32 inClientID, UInt32 inOperationID, UInt32 inIOBufferFrameSize,
                                        const AudioServerPlugInIOCycleInfo *inIOCycleInfo, void *ioMainBuffer, void *ioSecondaryBuffer) {
    (void)inClientID; (void)inIOCycleInfo; (void)ioSecondaryBuffer;
    if (inDriver != gDriverRef || inDeviceObjectID != kObjectID_Device) return kAudioHardwareBadObjectError;
    if (inStreamObjectID != kObjectID_Stream_Input) return kAudioHardwareBadStreamError;
    if (inOperationID != kAudioServerPlugInIOOperationReadInput) return 0;
#ifdef WAND_DRIVER_TEST
    gInRealtimeIO = 1;
#endif
    // Held across the copy: StopIO unmaps only after it takes this same mutex.
    pthread_mutex_lock(&gStateMutex);
    if (gIOCount == 0 || gRing == NULL) {
        pthread_mutex_unlock(&gStateMutex);
        memset(ioMainBuffer, 0, (size_t)inIOBufferFrameSize * sizeof(Float32));
#ifdef WAND_DRIVER_TEST
        gInRealtimeIO = 0;
#endif
        return 0;
    }
    RingConsume(gRing, ioMainBuffer, inIOBufferFrameSize);
    pthread_mutex_unlock(&gStateMutex);
#ifdef WAND_DRIVER_TEST
    gInRealtimeIO = 0;
#endif
    return 0;
}

static OSStatus Wand_EndIOOperation(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID,
                                         UInt32 inOperationID, UInt32 inIOBufferFrameSize,
                                         const AudioServerPlugInIOCycleInfo *inIOCycleInfo) {
    (void)inClientID; (void)inOperationID; (void)inIOBufferFrameSize; (void)inIOCycleInfo;
    if (inDriver != gDriverRef || inDeviceObjectID != kObjectID_Device) return kAudioHardwareBadObjectError;
    return 0;
}

#pragma mark Factory

static AudioServerPlugInDriverInterface gInterface = {
    NULL,
    Wand_QueryInterface,
    Wand_AddRef,
    Wand_Release,
    Wand_Initialize,
    Wand_CreateDevice,
    Wand_DestroyDevice,
    Wand_AddDeviceClient,
    Wand_RemoveDeviceClient,
    Wand_PerformDeviceConfigurationChange,
    Wand_AbortDeviceConfigurationChange,
    Wand_HasProperty,
    Wand_IsPropertySettable,
    Wand_GetPropertyDataSize,
    Wand_GetPropertyData,
    Wand_SetPropertyData,
    Wand_StartIO,
    Wand_StopIO,
    Wand_GetZeroTimeStamp,
    Wand_WillDoIOOperation,
    Wand_BeginIOOperation,
    Wand_DoIOOperation,
    Wand_EndIOOperation,
};

// Named in Info.plist under CFPlugInFactories.
__attribute__((visibility("default")))
void *Wand_Create(CFAllocatorRef inAllocator, CFUUIDRef inRequestedTypeUUID) {
    (void)inAllocator;
    if (CFEqual(inRequestedTypeUUID, kAudioServerPlugInTypeUUID)) return gDriverRef;
    return NULL;
}
