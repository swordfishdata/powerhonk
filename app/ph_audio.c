#include "ph_audio.h"
#include <AudioUnit/AudioUnit.h>
#include <CoreAudio/CoreAudio.h>
#include <CoreServices/CoreServices.h>
#include <stdlib.h>
#include <string.h>

/* Hardware buffer, about 93 ms at 44.1 kHz. The usual 512 frames ran dry when
   the machine stalled, as when taking a screenshot, and the hardware then
   repeats what it last had: a loud honk. A player does not need low latency. */
#define DEVICE_FRAMES 4096

struct ph_audio {
    AudioUnit unit;
    ph_audio_fn fn;
    void *ctx;
    AudioDeviceID device;
    UInt32 frames, before;
    volatile long overloads;
};

static OSStatus overloaded(AudioDeviceID d, UInt32 ch, Boolean input, AudioDevicePropertyID id, void *ref)
{
    ((ph_audio *)ref)->overloads++;
    return noErr;
}

/* Best effort: the defaults still play. Before AudioUnitInitialize. */
static void enlarge_buffer(ph_audio *a)
{
    UInt32 size = sizeof(a->device), want = DEVICE_FRAMES;
    AudioValueRange range;

    if (AudioUnitGetProperty(a->unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                             &a->device, &size) != noErr || a->device == kAudioDeviceUnknown) {
        size = sizeof(a->device);
        if (AudioHardwareGetProperty(kAudioHardwarePropertyDefaultOutputDevice, &size, &a->device) != noErr) return;
    }
    size = sizeof(a->before);
    AudioDeviceGetProperty(a->device, 0, false, kAudioDevicePropertyBufferFrameSize, &size, &a->before);
    size = sizeof(range);
    if (AudioDeviceGetProperty(a->device, 0, false, kAudioDevicePropertyBufferFrameSizeRange, &size, &range) == noErr) {
        if (want > range.mMaximum) want = (UInt32)range.mMaximum;
        if (want < range.mMinimum) want = (UInt32)range.mMinimum;
    }
    AudioUnitSetProperty(a->unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &want, sizeof(want));
    AudioDeviceSetProperty(a->device, NULL, 0, false, kAudioDevicePropertyBufferFrameSize, sizeof(want), &want);
    size = sizeof(a->frames);
    AudioDeviceGetProperty(a->device, 0, false, kAudioDevicePropertyBufferFrameSize, &size, &a->frames);
    AudioDeviceAddPropertyListener(a->device, 0, false, kAudioDeviceProcessorOverload, overloaded, a);
}

static void forget_device(ph_audio *a)
{
    if (a->device) AudioDeviceRemovePropertyListener(a->device, 0, false, kAudioDeviceProcessorOverload, overloaded);
}

static OSStatus render(void *ref, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *when,
                       UInt32 bus, UInt32 frames, AudioBufferList *io)
{
    ph_audio *a = ref;
    a->fn(a->ctx, io->mBuffers[0].mData, (long)frames);
    return noErr;
}

ph_audio *ph_audio_start(int rate, ph_audio_fn fn, void *ctx, long *code)
{
    ComponentDescription desc;
    AudioStreamBasicDescription fmt;
    AURenderCallbackStruct cb;
    Component comp;
    OSStatus e;
    ph_audio *a = calloc(1, sizeof(*a));

    *code = memFullErr;
    if (a == NULL) return NULL;
    a->fn = fn;
    a->ctx = ctx;
    memset(&desc, 0, sizeof(desc));
    desc.componentType = kAudioUnitType_Output;
    desc.componentSubType = kAudioUnitSubType_DefaultOutput;
    desc.componentManufacturer = kAudioUnitManufacturer_Apple;
    memset(&fmt, 0, sizeof(fmt));
    fmt.mSampleRate = rate;             /* the unit converts to the hardware rate */
    fmt.mFormatID = kAudioFormatLinearPCM;
    fmt.mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked | kAudioFormatFlagsNativeEndian;
    fmt.mBytesPerPacket = fmt.mBytesPerFrame = 4;
    fmt.mFramesPerPacket = 1;
    fmt.mChannelsPerFrame = 2;
    fmt.mBitsPerChannel = 16;
    cb.inputProc = render;
    cb.inputProcRefCon = a;

    comp = FindNextComponent(NULL, &desc);
    e = comp ? OpenAComponent(comp, &a->unit) : cantFindHandler;
    if (e != noErr) { free(a); *code = e; return NULL; }
    enlarge_buffer(a);
    if ((e = AudioUnitSetProperty(a->unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input,
                                  0, &fmt, sizeof(fmt))) == noErr
        && (e = AudioUnitSetProperty(a->unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input,
                                     0, &cb, sizeof(cb))) == noErr
        && (e = AudioUnitInitialize(a->unit)) == noErr
        && (e = AudioOutputUnitStart(a->unit)) == noErr) {
        *code = noErr;
        return a;
    }
    forget_device(a);
    CloseComponent(a->unit);
    free(a);
    *code = e;
    return NULL;
}

void ph_audio_volume(ph_audio *a, float volume)
{
    if (a) AudioUnitSetParameter(a->unit, kHALOutputParam_Volume, kAudioUnitScope_Global, 0, volume, 0);
}

void ph_audio_info(const ph_audio *a, long *frames, long *before, long *overloads)
{
    *frames = (long)a->frames;
    *before = (long)a->before;
    *overloads = a->overloads;
}

void ph_audio_stop(ph_audio *a)
{
    if (a == NULL) return;
    AudioOutputUnitStop(a->unit);
    forget_device(a);
    AudioUnitUninitialize(a->unit);
    CloseComponent(a->unit);
    free(a);
}
