#pragma once

#include <SDL2/SDL.h>
#include <cstdint>

#ifdef __cplusplus
extern "C" {
#endif

// Initializes iOS Documents directory as CWD, copies bundled fallback font,
// configures AVAudioSession, disables idle timer, and checks for EoSD data files.
// Returns 1 if ready to start, 0 if user dismissed missing-files notice.
int TH06_InitIOS(void);

// Attaches native UIKit touch-control overlay (virtual 8-way stick + action buttons)
// on top of the SDL2 UIWindow.
void TH06_AttachTouchOverlay(SDL_Window *window);

// Updates touch overlay layout after orientation / size changes.
void TH06_UpdateTouchOverlayLayout(void);

// Returns current TH_BUTTON_* bitmask from touch controls.
uint16_t TH06_GetTouchButtons(void);

// Returns top safe-area inset in physical pixels (for portrait viewport alignment).
int TH06_GetTopSafeInsetPixels(void);

// Returns path to bundled read-only gamedata directory inside TH06.app (or NULL).
const char *TH06_GetBundleDataDir(void);

// Opens a BGM track (.wav on disk, or hardware-decoded .m4a wrapped as RIFF WAV SDL_RWops).
SDL_RWops *TH06_OpenBGMStream(const char *path);

#ifdef __cplusplus
}
#endif
