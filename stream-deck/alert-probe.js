// Append to the AlertBox JS. Change SUBSCRIPTION for each variation.
(() => {
    const event = 'SUBSCRIPTION';
    const ms = Math.min(15000, Math.round(Number('{{widgetDuration}}') * 1000));
    const cue = () => console.error('MELK_' + event + '_PLAYING_V2 ' + Date.now() + ' ' + ms);
    if (videoSrc && (videoEl.paused || !videoEl.currentTime))
        videoEl.addEventListener('playing', cue, {once: true});
    else if (!videoSrc && imgEl && !imgEl.complete)
        imgEl.addEventListener('load', cue, {once: true});
    else requestAnimationFrame(cue);
})();
