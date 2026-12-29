//go:build cgo

// What the app calls (lib/data/party/voice_lg.dart, through dart:ffi). Every string handed
// back is the caller's to free with CineAniPlexVoiceFree; NULL means no error.
package main

/*
#include <stdlib.h>
*/
import "C"

import "unsafe"

//export CineAniPlexVoiceJoin
func CineAniPlexVoiceJoin(url, token *C.char) {
	join(C.GoString(url), C.GoString(token))
}

//export CineAniPlexVoiceLeave
func CineAniPlexVoiceLeave() {
	leave()
}

//export CineAniPlexVoiceState
func CineAniPlexVoiceState() *C.char {
	return C.CString(snapshotJSON())
}

//export CineAniPlexVoiceSetDeafened
func CineAniPlexVoiceSetDeafened(on C.int) {
	mu.Lock()
	deafened = on != 0
	mu.Unlock()
}

//export CineAniPlexVoiceSetVolume
func CineAniPlexVoiceSetVolume(identity *C.char, volume C.double) {
	mu.Lock()
	volumes[C.GoString(identity)] = float64(volume)
	mu.Unlock()
}

//export CineAniPlexVoicePlayWav
func CineAniPlexVoicePlayWav(path *C.char, volume C.double) *C.char {
	if err := playWav(C.GoString(path), float64(volume)); err != nil {
		return C.CString(err.Error())
	}
	return nil
}

//export CineAniPlexVoiceFree
func CineAniPlexVoiceFree(p *C.char) {
	C.free(unsafe.Pointer(p))
}
