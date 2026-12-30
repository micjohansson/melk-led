import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {runInNewContext} from 'node:vm';

const script = readFileSync(new URL('../../alert-probe.js', import.meta.url), 'utf8');
for (const [event, media, seconds, ms] of [
    ['SUBSCRIPTION', 'video', 6.5, 6500],
    ['GIFT', 'playing', 20, 15000],
    ['RAID', 'image', 8, 8000],
    ['TIP', 'cached', 5, 5000],
    ['CHEER', 'video', 10, 10000],
]) {
    test(event + ' signals once on playback', () => {
        const messages = [];
        const videoEl = Object.assign(new EventTarget(), {paused: media === 'video', currentTime: 1});
        const imgEl = Object.assign(new EventTarget(), {complete: media === 'cached'});
        runInNewContext(script.replaceAll('SUBSCRIPTION', event).replace('{{widgetDuration}}', seconds), {
            videoEl, imgEl, videoSrc: ['video','playing'].includes(media) ? 'clip' : '',
            requestAnimationFrame: fn => fn(), Date: {now: () => 1798395538937},
            console: {error: message => messages.push(message)}
        });
        if (media === 'video' || media === 'image') assert.deepEqual(messages, []);
        for (let i = 0; i < 2; i++) {
            videoEl.dispatchEvent(new Event('playing'));
            imgEl.dispatchEvent(new Event('load'));
        }
        assert.deepEqual(messages, [`MELK_${event}_PLAYING_V2 1798395538937 ${ms}`]);
    });
}
