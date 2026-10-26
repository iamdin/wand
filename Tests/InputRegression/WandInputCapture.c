#include <CoreGraphics/CoreGraphics.h>
#include <stdio.h>
#include <stdlib.h>

/* Test double at the CGEventPost boundary. Swallows the event so a regression
   never delivers key presses to other apps. Not used by Wand itself. */
#define DYLD_INTERPOSE(_replacement, _replacee) \
    __attribute__((used)) static struct { const void *replacement; const void *replacee; } \
    _interpose_##_replacee __attribute__((section("__DATA,__interpose"))) = { \
        (const void *)(unsigned long)&_replacement, (const void *)(unsigned long)&_replacee };

static FILE *wand_open(void) {
    const char *path = getenv("WAND_INPUT_CAPTURE");
    return path ? fopen(path, "a") : NULL;
}

__attribute__((constructor))
static void wand_input_capture_ready(void) {
    FILE *f = wand_open();
    if (!f) return;
    fputs("ready\n", f);
    fclose(f);
}

static void wand_capture_CGEventPost(CGEventTapLocation tap, CGEventRef event) {
    (void)tap;
    FILE *f = wand_open();
    if (!f) return;
    unsigned type = event ? (unsigned)CGEventGetType(event) : 0;
    long long key = event ? CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode) : -1;
    long long repeat = event ? CGEventGetIntegerValueField(event, kCGKeyboardEventAutorepeat) : 0;
    unsigned long long flags = event ? (unsigned long long)CGEventGetFlags(event) : 0;
    fprintf(f, "post type=%u key=%lld repeat=%lld flags=%llx\n", type, key, repeat, flags);
    fclose(f);
}

DYLD_INTERPOSE(wand_capture_CGEventPost, CGEventPost)
