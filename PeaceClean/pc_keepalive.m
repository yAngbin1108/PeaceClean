//
//  pc_keepalive.m
//  PeaceClean
//
//  用 AVAudioPlayer 循环播放一段 1 秒静音 WAV，让 App 在后台保持运行
//  （配合 Info.plist 的 UIBackgroundModes=audio）。
//

#import "pc_keepalive.h"
#import <AVFoundation/AVFoundation.h>
#import <Foundation/Foundation.h>

static AVAudioPlayer *gKeepAlivePlayer = nil;

static NSData *pc_silent_wav(void)
{
    const uint32_t sampleRate = 8000;
    const uint32_t numSamples = sampleRate; // 1 秒，单声道 16-bit
    const uint32_t dataSize = numSamples * 2;
    NSMutableData *d = [NSMutableData dataWithCapacity:44 + dataSize];
    const char *riff = "RIFF"; [d appendBytes:riff length:4];
    uint32_t chunk = 36 + dataSize; [d appendBytes:&chunk length:4];
    const char *wave = "WAVE"; [d appendBytes:wave length:4];
    const char *fmt = "fmt "; [d appendBytes:fmt length:4];
    uint32_t fmtSize = 16; [d appendBytes:&fmtSize length:4];
    uint16_t audioFormat = 1; [d appendBytes:&audioFormat length:2];
    uint16_t channels = 1; [d appendBytes:&channels length:2];
    [d appendBytes:&sampleRate length:4];
    uint32_t byteRate = sampleRate * 2; [d appendBytes:&byteRate length:4];
    uint16_t blockAlign = 2; [d appendBytes:&blockAlign length:2];
    uint16_t bits = 16; [d appendBytes:&bits length:2];
    const char *dat = "data"; [d appendBytes:dat length:4];
    [d appendBytes:&dataSize length:4];
    [d increaseLengthBy:dataSize]; // 全 0 = 静音
    return d;
}

void pc_keepalive_start(void)
{
    if (gKeepAlivePlayer && gKeepAlivePlayer.isPlaying) return;
    NSError *err = nil;
    AVAudioSession *session = [AVAudioSession sharedInstance];
    [session setCategory:AVAudioSessionCategoryPlayback
             withOptions:AVAudioSessionCategoryOptionMixWithOthers
                   error:&err];
    [session setActive:YES error:&err];
    gKeepAlivePlayer = [[AVAudioPlayer alloc] initWithData:pc_silent_wav() error:&err];
    if (!gKeepAlivePlayer) {
        NSLog(@"[KEEPALIVE] player init failed: %@", err);
        return;
    }
    gKeepAlivePlayer.numberOfLoops = -1;
    gKeepAlivePlayer.volume = 0.0;
    [gKeepAlivePlayer prepareToPlay];
    [gKeepAlivePlayer play];
    NSLog(@"[KEEPALIVE] silent audio started (playing=%d)", (int)gKeepAlivePlayer.isPlaying);
}

void pc_keepalive_stop(void)
{
    if (gKeepAlivePlayer) {
        [gKeepAlivePlayer stop];
        gKeepAlivePlayer = nil;
    }
}
