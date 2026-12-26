#import <Cocoa/Cocoa.h>
#import "PHDisplay.h"
#import "PHLogin.h"
#include "../core/ph_player.h"
#include "ph_audio.h"

@interface PHController : NSObject
{
    NSWindow *window;
    NSTableView *albumTable, *trackTable;
    NSSearchField *search;
    NSButton *playButton;
    PHDisplay *display;
    PHArtView *art;
    NSTextField *artAlbum, *artArtist, *artDetail, *fileTitle, *fileInfo, *status;
    NSMutableDictionary *artCache;      /* cover id to NSImage */
    NSSlider *volume;
    PHLogin *login;

    ph_client client;
    BOOL connected, saveLogin;
    NSArray *allAlbums, *albums;        /* dictionaries; albums is filtered */
    NSArray *tracks;                    /* of the selected album */
    int libraryRequest, trackRequest;   /* replies to older requests are dropped */

    NSArray *queue;                     /* what is playing */
    int current;
    int playRequest;
    ph_player *player;
    ph_player *volatile feeding;        /* what the audio thread reads */
    ph_player *nextPlayer;              /* opened early */
    BOOL chained;                       /* nextPlayer follows without a gap */
    BOOL preloading;                    /* asked for, successfully or not */
    int endTicks;
    ph_audio *audio;
    BOOL stayPaused;                    /* jumped while paused */
}
- (void)start;
- (void)stop;
- (void)showLogin:(id)sender;
- (void)togglePlay:(id)sender;
- (void)next:(id)sender;
- (void)previous:(id)sender;
@end
