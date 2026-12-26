#include "ph_audio.h"
#include <AudioUnit/AudioUnit.h>
#include <CoreServices/CoreServices.h>
#include <stdlib.h>
#include <string.h>

struct ph_audio { AudioUnit unit; ph_audio_fn fn; void *ctx; };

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
    if ((e = AudioUnitSetProperty(a->unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input,
                                  0, &fmt, sizeof(fmt))) == noErr
        && (e = AudioUnitSetProperty(a->unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input,
                                     0, &cb, sizeof(cb))) == noErr
        && (e = AudioUnitInitialize(a->unit)) == noErr
        && (e = AudioOutputUnitStart(a->unit)) == noErr) {
        *code = noErr;
        return a;
    }
    CloseComponent(a->unit);
    free(a);
    *code = e;
    return NULL;
}

void ph_audio_volume(ph_audio *a, float volume)
{
    if (a) AudioUnitSetParameter(a->unit, kHALOutputParam_Volume, kAudioUnitScope_Global, 0, volume, 0);
}

void ph_audio_stop(ph_audio *a)
{
    if (a == NULL) return;
    AudioOutputUnitStop(a->unit);
    AudioUnitUninitialize(a->unit);
    CloseComponent(a->unit);
    free(a);
}
