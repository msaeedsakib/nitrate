# What the app needs from a video

The look, the story, the pacing, the libraries and the way you work are yours. The app only needs to be able to open the video, move to any moment in it, and let its owner change things afterwards. This page is about that and nothing else.

## The folder

A video is a folder with a `video.json` and whatever files you make:

```json
{
  "width": 1080, "height": 1920, "fps": 30,
  "controls": [
    { "name": "accent", "label": "Accent colour", "type": "color", "value": "#ffd166" }
  ],
  "scenes": [
    { "name": "Coin drops", "page": "scenes/coin/index.html", "length": 4.5 },
    { "name": "Inside", "page": "scenes/inside/index.html", "length": 6, "overlap": 0.5 }
  ],
  "sounds": [
    { "name": "Coin clink", "file": "sounds/clink.wav", "scene": "Coin drops", "at": 1.2, "volume": 0.8 },
    { "name": "Music", "file": "sounds/music.wav", "at": 0, "volume": 0.4 }
  ],
  "captions": [
    { "text": "You press B4.", "scene": "Coin drops", "from": 0.3, "to": 1.8 }
  ],
  "captionsPage": "captions/index.html"
}
```

- Times are in seconds. `fps` is 30 or 60. Scene names are unique.
- Scenes play in order. `overlap` is how long a scene starts before the one under it ends, so this example lasts 10 seconds. It lies on top, so with a transparent background it can reveal, wipe or morph in any way you draw. A video can also be one single scene.
- A sound or caption with a `scene` counts from the start of that scene and moves with it. Without one it counts from the start of the video.
- Keep each sound in its own file, WAV, M4A or MP3: voice, music and every effect apart. `volume` 1 is the file as it is, 0 is silent.
- A sound's `file` can also be a clip, MP4 or MOV: then its sound is used. `cutStart` and `cutEnd` leave out that many seconds at its start and end. Sound that a page plays itself is not heard.
- `captionsPage` is optional: a transparent page over the whole video that draws the captions your way.
- `controls` here reach every scene and the captions page. Use them for what several scenes share.

## A scene

A scene is a web page that fills `width` × `height`. Use anything that runs in Safari: HTML, CSS, SVG, canvas, WebGL, WebGPU, Three.js, any library. Put libraries, fonts, pictures and clips in the video's folder and load them from there, not from the internet. Paths starting with `/` begin at the video's folder.

When everything has loaded, the page sets `window.scene`:

```js
window.scene = {
  draw(t) {},
  controls: [{ name: 'headline', label: 'Headline', type: 'text', value: 'It is not stealing' }],
  set(name, value) {}
}
```

- `draw(t)` shows the scene at `t` seconds. The app calls it for any moment in any order, so the same `t` must always give the same picture: no `Date`, no timers, no unseeded `Math.random`, nothing carried over from the previous call. It may be async.
- CSS animations and `element.animate()` are moved to `t` by the app. If they are all you use, leave `draw` out.
- For footage, set `video.currentTime` in `draw`. The app waits for the frame, then calls `draw` again so you can paint it to a canvas or texture.
- `controls` are the things its owner may want to change later without you: words, colours, sizes, speeds, a picture. `type` is `text`, `number` (with `min` and `max`), `color` (`#rrggbb`), `choice` (with `options`) or `file` (a path starting with `/`).
- `set` changes one control, and the next `draw` shows it. After the page has loaded, the app calls it for every video-wide control and for every control its owner has changed. A number arrives as a number, everything else as a string.
- Put `data-control="headline"` on the element a control belongs to, so that clicking it leads there. For something drawn on a canvas, lay an empty element with that attribute over it.
- `quality(q)` is optional, for scenes that are heavy to draw. `q` is 1, 0.5 or 0.25: draw with that share of the pixels in each direction, and keep the picture otherwise the same. Only the preview uses it. Exports are always at 1.

A captions page works the same way and can have controls too. It gets its captions through `set('captions', [{ text, from, to }])`, in seconds from the start of the video, again after every change. `captions` itself is not listed as a control.
