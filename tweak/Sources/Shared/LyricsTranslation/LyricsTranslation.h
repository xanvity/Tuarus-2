// A song's lines translated into any language by Gemini, on the user's own API key, at a tap in the
// lyrics' corner menu. The key lives in the Keychain, not in the settings, so a settings export never
// carries it. Only the lyrics' text and the language go out, to Google's Gemini API.
#import <UIKit/UIKit.h>
// Exposes the Swift implementation of SGOnDeviceTranslation to Objective-C callers.
// The generated header owns the interface; do not redeclare the Swift class below.
#import "spotifyglass-Swift.h"

@class SGKaraokeLine, SGModRow;

BOOL SGGeminiKeySet(void);
NSString *SGGeminiAPIKey(void);
SGModRow *SGGeminiSharedKeyRow(void);

// Posted on the main thread when the saved translations are deleted or Translate any song changes: the lyrics
// page syncs its song again and redraws.
extern NSNotificationName const SGLyricsTranslationsDidChangeNotification;

// On: the translate menu is offered for every song, not only those found in another language.
#define SGKeyLyricsTranslateEverySong @"spotifyglass.lyrics.translateEverySong"
SGModRow *SGTranslateEverySongRow(void);

// One translation per line, in order, or nil and a message to show. Main queue. The same song in the
// same language is asked once a launch.
void SGLyricsTranslateWithGemini(NSString *trackID, NSArray<SGKaraokeLine *> *lines, NSString *languageTag,
                                 void (^done)(NSArray<NSString *> *translations, NSString *error));

// "“Title” by Artist" for a track the player or the local files know, for a translator's instructions; else nil.
NSString *SGLyricsSongName(NSString *trackID);

// The language a translation is asked in: the Lyrics page's, else the phone's own.
NSString *SGLyricsGeminiLanguage(void);

// Gemini's reply read: one translation per line when it has exactly `count`, else nil and in `problem`
// why not (the key, the limit, a filter, a recitation stop, a line count that does not match).
NSArray<NSString *> *SGGeminiTranslationsIn(id root, NSInteger status, NSError *error, NSUInteger count, NSString **problem);

// The Lyrics page's row: shows whether a key is set, and sets or removes it.
SGModRow *SGGeminiKeyRow(void);

// SGOnDeviceTranslation is declared by spotifyglass-Swift.h (OnDeviceTranslation.swift).

// SavedTranslations.m: a song's translations kept on disk by track and language, matched to lines by their text.
// The saved ones are the truth for translations made here: syncing fills the lines with no translation from them,
// and takes a made translation off a line that has none saved (after Delete). Main thread.
void SGLyricsSyncSavedTranslation(NSString *track, NSString *language, NSArray<SGKaraokeLine *> *lines);
void SGLyricsSaveTranslation(NSString *track, NSString *language, NSArray<SGKaraokeLine *> *lines);
// The Lyrics page's row: how many songs are kept, and a tap to delete them.
SGModRow *SGSavedTranslationsRow(void);
