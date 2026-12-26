/* On-target check that a 10.4 default output AudioUnit accepts what the
   decoders will produce: native-endian, interleaved 16-bit stereo at 44.1 kHz.
   Plays 440 Hz for 1 s left, 1 s right, 1 s both, then prints statistics. */
#include <AudioUnit/AudioUnit.h>
#include <CoreServices/CoreServices.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <sys/time.h>
#include <unistd.h>

#define RATE   44100
#define TOTAL  (3 * RATE)
#define FADE   (RATE / 100)

typedef struct {
    double phase;
    volatile UInt32 frames;
    volatile UInt32 callbacks;
    volatile UInt32 maxFrames;
    volatile UInt32 badLayout;
} Tone;

static OSStatus render(void *ref, AudioUnitRenderActionFlags *flags,
                       const AudioTimeStamp *when, UInt32 bus, UInt32 count,
                       AudioBufferList *io)
{
    Tone *t = (Tone *)ref;
    SInt16 *out = (SInt16 *)io->mBuffers[0].mData;
    UInt32 i;

    if (io->mNumberBuffers != 1 || io->mBuffers[0].mDataByteSize < count * 4) {
        t->badLayout++;
        for (i = 0; i < io->mNumberBuffers; i++)
            memset(io->mBuffers[i].mData, 0, io->mBuffers[i].mDataByteSize);
        return noErr;
    }
    for (i = 0; i < count; i++) {
        UInt32 n = t->frames + i, pos = n % RATE, sec = n / RATE;
        double gain = 0.0;
        SInt16 s;

        if (n < TOTAL) {
            gain = 0.2;
            if (pos < FADE) gain *= (double)pos / FADE;
            if (pos >= RATE - FADE) gain *= (double)(RATE - pos) / FADE;
        }
        s = (SInt16)(32767.0 * gain * sin(t->phase));
        t->phase += 2.0 * M_PI * 440.0 / RATE;
        if (t->phase > 2.0 * M_PI) t->phase -= 2.0 * M_PI;
        out[2 * i]     = sec == 1 ? 0 : s;
        out[2 * i + 1] = sec == 0 ? 0 : s;
    }
    t->frames += count;
    t->callbacks++;
    if (count > t->maxFrames) t->maxFrames = count;
    return noErr;
}

static int failed(const char *what, OSStatus err)
{
    if (err != noErr) fprintf(stderr, "FAIL %s: %ld\n", what, (long)err);
    return err != noErr;
}

static double now(void)
{
    struct timeval tv;
    gettimeofday(&tv, NULL);
    return tv.tv_sec + tv.tv_usec / 1e6;
}

int main(void)
{
    ComponentDescription desc;
    AudioStreamBasicDescription fmt, hw;
    AURenderCallbackStruct cb;
    Component comp;
    AudioUnit unit;
    Tone tone;
    UInt32 size = sizeof(hw);
    double start, elapsed;

    memset(&desc, 0, sizeof(desc));
    memset(&fmt, 0, sizeof(fmt));
    memset(&tone, 0, sizeof(tone));
    desc.componentType = kAudioUnitType_Output;
    desc.componentSubType = kAudioUnitSubType_DefaultOutput;
    desc.componentManufacturer = kAudioUnitManufacturer_Apple;

    comp = FindNextComponent(NULL, &desc);
    if (comp == NULL) { fprintf(stderr, "FAIL no default output unit\n"); return 1; }
    if (failed("OpenAComponent", OpenAComponent(comp, &unit))) return 1;

    fmt.mSampleRate = RATE;
    fmt.mFormatID = kAudioFormatLinearPCM;
    fmt.mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked
                     | kAudioFormatFlagsNativeEndian;
    fmt.mBytesPerPacket = fmt.mBytesPerFrame = 4;
    fmt.mFramesPerPacket = 1;
    fmt.mChannelsPerFrame = 2;
    fmt.mBitsPerChannel = 16;
    cb.inputProc = render;
    cb.inputProcRefCon = &tone;

    if (failed("set format", AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat,
                kAudioUnitScope_Input, 0, &fmt, sizeof(fmt)))
        || failed("set callback", AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback,
                kAudioUnitScope_Input, 0, &cb, sizeof(cb)))
        || failed("initialize", AudioUnitInitialize(unit))
        || failed("get hardware format", AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat,
                kAudioUnitScope_Output, 0, &hw, &size)))
        return 1;
    printf("hardware: %.0f Hz, %lu channels, %lu bits\n", hw.mSampleRate,
           (unsigned long)hw.mChannelsPerFrame, (unsigned long)hw.mBitsPerChannel);
    printf("playing: left, right, both...\n");

    start = now();
    if (failed("start", AudioOutputUnitStart(unit))) return 1;
    while (tone.frames < TOTAL + RATE / 4 && now() - start < 10.0)
        usleep(20000);
    elapsed = now() - start;
    if (failed("stop", AudioOutputUnitStop(unit))) return 1;
    AudioUnitUninitialize(unit);
    CloseComponent(unit);

    printf("%lu frames in %lu callbacks (max %lu) over %.2f s = %.0f frames/s, bad buffers %lu\n",
           (unsigned long)tone.frames, (unsigned long)tone.callbacks,
           (unsigned long)tone.maxFrames, elapsed, tone.frames / elapsed,
           (unsigned long)tone.badLayout);
    if (tone.frames < TOTAL || tone.badLayout) { printf("FAIL\n"); return 1; }
    printf("OK\n");
    return 0;
}
