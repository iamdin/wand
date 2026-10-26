// Shared-memory audio ring between wand-helper (single writer, root) and the Wand HAL
// driver (reader, inside coreaudiod). Mono Float32 at 48 kHz. Plain C so the driver can include it.
// shortcut: one writer; a reader that falls behind by a full ring (341 ms) races the writer.
#ifndef REMOTEMIC_AUDIO_RING_H
#define REMOTEMIC_AUDIO_RING_H

#include <stdint.h>
#include <stdatomic.h>

#define WAND_SHM_NAME        "/dev.vibest.wand.audio"   // <= 31 chars, leading slash
#define WAND_MAGIC           0x574E4431u              // 'WND1'
#define WAND_VERSION         1u
#define WAND_SAMPLE_RATE     48000u
#define WAND_RING_FRAMES     16384u                   // ~341 ms, power of two
#define WAND_RING_MASK       (WAND_RING_FRAMES - 1u)

typedef struct {
    uint32_t magic;
    uint32_t version;
    uint32_t sampleRate;
    uint32_t capacity;                  // WAND_RING_FRAMES
    _Atomic uint64_t writeFrame;        // total frames ever written; next write goes to writeFrame & MASK
    _Atomic uint64_t lastWriteHostTime; // mach_absolute_time() of the last write
    _Atomic uint32_t active;            // 1 while the remote is streaming voice
    uint32_t reserved;
    float samples[WAND_RING_FRAMES];
} WandAudioRing;

// Creates (or reopens) /dev.vibest.wand.audio mode 0666 so a non-root reader can map it. NULL on failure.
WandAudioRing *wand_ring_open_writer(void);
// Same with an explicit segment name (tests). The name must start with '/' and be at most 31 bytes.
WandAudioRing *wand_ring_open_writer_named(const char *name);
void wand_ring_close(WandAudioRing *ring);
void wand_ring_init(WandAudioRing *ring);
// count may be larger than the ring; only the newest WAND_RING_FRAMES samples are stored.
void wand_ring_write(WandAudioRing *ring, const float *samples, uint32_t count);
void wand_ring_set_active(WandAudioRing *ring, uint32_t active);
uint64_t wand_ring_written(const WandAudioRing *ring);
float wand_ring_at(const WandAudioRing *ring, uint32_t index);

#endif
