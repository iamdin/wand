#include "AudioRing.h"

#include <fcntl.h>
#include <mach/mach_time.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

void wand_ring_init(WandAudioRing *ring) {
    memset(ring, 0, sizeof(*ring));
    ring->magic = WAND_MAGIC;
    ring->version = WAND_VERSION;
    ring->sampleRate = WAND_SAMPLE_RATE;
    ring->capacity = WAND_RING_FRAMES;
}

WandAudioRing *wand_ring_open_writer_named(const char *name) {
    int fd = shm_open(name, O_CREAT | O_RDWR, 0666);
    if (fd < 0) return NULL;
    // macOS allows ftruncate on a POSIX shm object only once, when it is still empty, and reports
    // st_size rounded up to a page. An existing segment that is large enough is reused as is;
    // a smaller one (older layout) is recreated.
    struct stat info;
    if (fstat(fd, &info) != 0) {
        close(fd);
        return NULL;
    }
    if (info.st_size == 0) {
        if (ftruncate(fd, (off_t)sizeof(WandAudioRing)) != 0) {
            close(fd);
            return NULL;
        }
    } else if (info.st_size < (off_t)sizeof(WandAudioRing)) {
        close(fd);
        if (shm_unlink(name) != 0) return NULL;
        return wand_ring_open_writer_named(name);
    }
    void *mem = mmap(NULL, sizeof(WandAudioRing), PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    close(fd);
    if (mem == MAP_FAILED) return NULL;
    WandAudioRing *ring = mem;
    if (ring->magic != WAND_MAGIC || ring->version != WAND_VERSION || ring->capacity != WAND_RING_FRAMES)
        wand_ring_init(ring);
    return ring;
}

WandAudioRing *wand_ring_open_writer(void) {
    return wand_ring_open_writer_named(WAND_SHM_NAME);
}

void wand_ring_close(WandAudioRing *ring) {
    if (ring) munmap(ring, sizeof(WandAudioRing));
}

void wand_ring_write(WandAudioRing *ring, const float *samples, uint32_t count) {
    if (count > WAND_RING_FRAMES) {
        samples += count - WAND_RING_FRAMES;
        count = WAND_RING_FRAMES;
    }
    uint64_t frame = atomic_load_explicit(&ring->writeFrame, memory_order_relaxed);
    uint32_t index = (uint32_t)(frame & WAND_RING_MASK);
    uint32_t first = count;
    if (index + count > WAND_RING_FRAMES) first = WAND_RING_FRAMES - index;
    memcpy(ring->samples + index, samples, (size_t)first * sizeof(float));
    if (first < count)
        memcpy(ring->samples, samples + first, (size_t)(count - first) * sizeof(float));
    atomic_store_explicit(&ring->lastWriteHostTime, mach_absolute_time(), memory_order_relaxed);
    atomic_store_explicit(&ring->writeFrame, frame + count, memory_order_release);
}

void wand_ring_set_active(WandAudioRing *ring, uint32_t active) {
    atomic_store_explicit(&ring->active, active, memory_order_release);
}

uint64_t wand_ring_written(const WandAudioRing *ring) {
    return atomic_load_explicit(&ring->writeFrame, memory_order_acquire);
}

float wand_ring_at(const WandAudioRing *ring, uint32_t index) {
    return ring->samples[index & WAND_RING_MASK];
}
