#import <Cocoa/Cocoa.h>
#import "PHDisplay.h"
#import "PHLogin.h"
#import "PHName.h"
#include "../core/ph_player.h"
#include "../core/ph_queue.h"
#include "ph_audio.h"

@interface PHController : NSObject
{
    NSWindow *window;
    NSTableView *albumTable, *trackTable;
    NSSearchField *search;
    NSString *searched;                 /* what the lists were last filtered by */
    NSButton *playButton;
    NSSegmentedControl *switcher;       /* albums or playlists */
    NSSegmentedControl *shuffleButton;  /* one segment, to match the switcher */
    NSSegmentedControl *repeatButton, *addButton;
    PHDisplay *display;
    PHArtView *art;
    NSTextField *artAlbum, *artArtist, *artDetail, *fileTitle, *fileAlbum, *fileInfo, *status;
    NSMutableDictionary *artCache;      /* cover id to NSImage */
    NSSlider *volume;
    PHLogin *login;
    PHName *namer;
    NSArray *newSongs;                  /* ids to put into the playlist being named */
    NSDictionary *renaming;             /* the playlist being named, nil if it is new */
    NSMutableArray *edits;              /* changes to playlists; the first is under way */
    BOOL reloadShown;                   /* its songs may differ from the server's */
    NSArray *dragTracks;                /* the list songs are being dragged from */
    NSIndexSet *dragRows;
    NSMutableSet *stars;                /* ids of starred songs, as far as seen */
    NSMutableDictionary *starsWanted;   /* id to BOOL: changes not sent yet */
    NSArray *starsSending;              /* ids of those under way */
    NSString *notice;                   /* shown once the playlists are back */

    ph_client client;
    BOOL connected, saveLogin;
    NSArray *allAlbums, *allPlaylists;  /* dictionaries */
    NSArray *albums;                    /* those of either kind on show, filtered */
    BOOL inPlaylists;
    NSDictionary *shown;                /* the one whose tracks are on show */
    NSArray *tracks;
    int libraryRequest, playlistRequest, trackRequest;   /* replies to older requests are dropped */

    NSArray *playList;                  /* what is playing, in its own order */
    NSArray *queue;                     /* the same in playing order */
    NSArray *nextRound;                 /* the order after this one, once decided */
    BOOL shuffle;
    int repeat;                         /* PH_REPEAT_... */
    ph_listen listen;
    int current;
    int playRequest;
    ph_player *player;
    ph_player *volatile feeding;        /* what the audio thread reads */
    ph_player *nextPlayer;              /* opened early */
    BOOL chained;                       /* nextPlayer follows without a gap */
    BOOL preloading;                    /* asked for, successfully or not */
    int endTicks;
    unsigned ticks;
    ph_audio *audio;
    BOOL stayPaused;                    /* jumped while paused */
}
- (void)start;
- (void)stop;
- (void)showLogin:(id)sender;
- (void)togglePlay:(id)sender;
- (void)next:(id)sender;
- (void)previous:(id)sender;
- (void)showAlbums:(id)sender;
- (void)showPlaylists:(id)sender;
- (void)toggleShuffle:(id)sender;
- (void)chooseRepeat:(id)sender;        /* the sender's tag is the mode */
- (void)shuffleAll:(id)sender;
- (void)find:(id)sender;
- (void)newPlaylist:(id)sender;
- (void)newPlaylistFromSelection:(id)sender;
- (void)renamePlaylist:(id)sender;
- (void)deletePlaylist:(id)sender;
- (void)removeSongs:(id)sender;
- (void)toggleStar:(id)sender;
@end
