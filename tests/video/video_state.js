// video_state.js — content-context script for marionette_snapshot.py `contentjs`: state of the
// first <video> on the page (playback position, frame counters, error).
const v = window.wrappedJSObject.document.querySelector("video");
if (!v) return { error: "no video" };
const q = v.getVideoPlaybackQuality();
return { visibility: window.wrappedJSObject.document.visibilityState, currentTime: v.currentTime, paused: v.paused, ended: v.ended, readyState: v.readyState,
         error: v.error ? v.error.message || String(v.error.code) : null,
         totalVideoFrames: q.totalVideoFrames, droppedVideoFrames: q.droppedVideoFrames };
