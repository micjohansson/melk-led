/* MELK signals the start of follower video playback once.
   OBS records this diagnostic marker at error level. */
function signalFollowerPlayback() {
    console.error('MELK_FOLLOW_PLAYING_V1 ' + Date.now());
}

if (videoSrc) {
    if (!videoEl.paused && videoEl.currentTime > 0) {
        signalFollowerPlayback();
    } else {
        videoEl.addEventListener('playing', signalFollowerPlayback, { once: true });
    }
}
