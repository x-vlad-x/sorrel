// site_video_state.js — content-context script for marionette_snapshot.py `contentjs`: state of the
// first <video> on a real site (position, frames, decoder names from mozRequestDebugInfo, HW flag).
// WebDriver awaits a returned promise (top-level await is not allowed in execute_script).
return (async () => {
  const d = window.wrappedJSObject.document;
  const v = d.querySelector("video");
  if (!v) return { url: d.location.href, title: d.title, error: "no video", body: d.body ? d.body.innerText.slice(0, 300) : "" };
  const q = v.getVideoPlaybackQuality();
  let dbg = null;
  try { dbg = await v.wrappedJSObject.mozRequestDebugInfo(); } catch (e) { dbg = String(e); }
  const r = dbg && dbg.decoder && dbg.decoder.reader ? dbg.decoder.reader : {};
  return { url: d.location.href, currentTime: v.currentTime, paused: v.paused, w: v.videoWidth, h: v.videoHeight,
           total: q.totalVideoFrames, dropped: q.droppedVideoFrames,
           videoDecoder: r.videoDecoderName, audioDecoder: r.audioDecoderName, videoHW: r.videoHardwareAccelerated,
           videoMime: r.videoType, audioMime: r.audioType };
})();
