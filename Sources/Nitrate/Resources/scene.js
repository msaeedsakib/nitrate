// The app puts this into every page before the page's own scripts, and calls `__nitrate` to load, move and change it.
{
  const post = (kind, text) => webkit.messageHandlers.nitrate.postMessage([kind, text])
  const property = (kind, name) => Object.getOwnPropertyDescriptor(kind.prototype, name)
  const redefine = (kind, name, change) =>
    Object.defineProperty(kind.prototype, name, { ...property(kind, name), ...change })

  // Notes

  const file = address => {
    const url = new URL(address, location.href)
    return url.protocol === 'scene:' ? decodeURIComponent(url.pathname) : url.href.slice(0, 100)
  }
  const told = (error, at = error?.sourceURL, line = error?.line) =>
    `${error}${at?.startsWith('scene:') ? ` (${file(at)}:${line})` : ''}`

  addEventListener('error', event => {
    if (event instanceof ErrorEvent) return post('thrown', told(event.error ?? event.message, event.filename, event.lineno))
    const address = event.target.currentSrc || event.target.src || event.target.href
    if (typeof address === 'string' && !/^(https?|wss?):/.test(address)) post('error', `${file(address)} could not be loaded.`)
  }, true)
  addEventListener('unhandledrejection', event => post('thrown', told(event.reason)))
  addEventListener('securitypolicyviolation', event => post('blocked', event.blockedURI))

  // The one way to the internet that neither the rules nor the policy of a page close.
  delete window.RTCPeerConnection
  delete window.webkitRTCPeerConnection

  // Sound

  const muted = property(HTMLMediaElement, 'muted')
  const { play } = HTMLMediaElement.prototype
  redefine(HTMLMediaElement, 'muted', { set() { muted.set.call(this, true) } })
  HTMLMediaElement.prototype.play = function () {
    muted.set.call(this, true)
    return play.call(this)
  }
  if (window.speechSynthesis) speechSynthesis.speak = () => {}

  // Footage

  // Every clip the page has moved, also one that is not in the page. A clip that was just loaded has a promise of its first
  // frame, since WebKit says `seeked` before that frame is there.
  const footage = new Map()
  const firstFrame = clip => new Promise(done => clip.requestVideoFrameCallback?.(done))
  const time = property(HTMLMediaElement, 'currentTime')
  redefine(HTMLMediaElement, 'currentTime', {
    set(t) {
      if (!footage.has(this) || this.readyState < 2) footage.set(this, firstFrame(this))
      this.preload = 'auto'
      time.set.call(this, t + 0.001)
    }
  })
  const hasSource = clip => clip.hasAttribute('src') || [1, 2].includes(clip.networkState)
  const isComing = clip => !clip.error && (clip.seeking || clip.readyState < 2) && hasSource(clip)
  const arrival = async clip => {
    while (isComing(clip)) {
      await new Promise(next => {
        for (const event of ['seeked', 'loadeddata', 'error', 'emptied']) clip.addEventListener(event, next, { once: true })
      })
    }
    if (clip.error) throw new Error(`${file(clip.currentSrc)} could not be played.`)
    // None comes when the clip already shows the right one. On a busy Mac it can take most of a second.
    if (clip.videoWidth) await Promise.race([footage.get(clip), new Promise(done => setTimeout(done, 1500))])
    footage.set(clip, null)
  }
  const arrivals = () => Promise.all([...footage.keys()].map(arrival))

  // Animations. CSS ones are held, since one that ends is not in `getAnimations` any more and could not be moved back.

  const held = new CSSStyleSheet()
  held.replaceSync('*, *::before, *::after { animation-play-state: paused !important }')
  document.adoptedStyleSheets = [held]

  const animations = new Set()
  const { animate } = Element.prototype
  Element.prototype.animate = function (...how) {
    const animation = animate.apply(this, how)
    animation.pause()
    return animation
  }
  const move = (animation, t) => {
    animation.pause()
    animation.currentTime = t * 1000
  }
  const newAnimations = () => document.getAnimations().filter(animation =>
    !animations.has(animation) && !(animation instanceof CSSTransition) && animation.timeline === document.timeline)
  const moveNewAnimations = t => {
    for (const animation of newAnimations()) {
      animations.add(animation)
      move(animation, t)
    }
  }
  const moveAnimations = t => {
    for (const animation of animations) animation.playState === 'idle' ? animations.delete(animation) : move(animation, t)
    moveNewAnimations(t)
  }

  // WebGPU. A picture of the page would show the frame before, so WebGPU draws into a canvas of its own, and the page's
  // canvas gets a copy of it after every draw. WebKit gives a frame only once and only until it shows the next one.

  const copies = new Map()
  const { getContext } = HTMLCanvasElement.prototype
  const { drawImage } = CanvasRenderingContext2D.prototype
  const copyCanvas = canvas => {
    const copy = copies.get(canvas)
    if (!copy?.isNew) return
    const to = getContext.call(canvas, '2d')
    to.globalCompositeOperation = 'copy'
    drawImage.call(to, copy.own, 0, 0)
    copy.isNew = false
  }
  HTMLCanvasElement.prototype.getContext = function (kind, ...options) {
    if (kind !== 'webgpu') return getContext.call(this, kind, ...options)
    if (copies.has(this)) return copies.get(this).context
    const own = document.createElement('canvas')
    const context = getContext.call(own, kind)
    if (!context) return null
    const { getCurrentTexture } = context
    const copy = { own, context, isNew: false }
    Object.defineProperty(context, 'canvas', { value: this })
    context.getCurrentTexture = () => {
      if (own.width !== this.width) own.width = this.width
      if (own.height !== this.height) own.height = this.height
      copy.isNew = true
      requestAnimationFrame(() => copyCanvas(this))
      return getCurrentTexture.call(context)
    }
    copies.set(this, copy)
    return context
  }
  CanvasRenderingContext2D.prototype.drawImage = function (image, ...where) {
    copyCanvas(image)
    drawImage.call(this, image, ...where)
  }

  // The preview. A page gets the moment of the video once and from then on follows the clock by itself, and so it also
  // shows and hides itself at its own start and end.

  const clock = Date.now
  const tolerance = .0005
  let stay = {}
  let isHidden = false
  const setHidden = hidden => {
    if (hidden === isHidden) return
    isHidden = hidden
    const { style } = document.documentElement
    hidden ? style.setProperty('clip-path', 'inset(50%)', 'important') : style.removeProperty('clip-path')
  }
  const drawIn = async ({ start, end, skip }, t, mine) => {
    const shows = start <= t + tolerance && t + tolerance < end
    if (!shows) return setHidden(true)
    await calls.draw(Math.max(0, t - start) + skip)
    if (stay === mine) setHidden(false)
  }
  // A frame lasts as many refreshes of the screen as the one before, until that is most of a frame away from the clock.
  // Rounding alone would leave out and repeat frames whenever the refreshes come close to the borders between frames.
  const playOn = (span, from, since, mine) => {
    const { fps, frames, start, end, skip } = span
    const begin = performance.now() - (clock() - since)
    let shown = NaN, changed = 0
    const step = async now => {
      if (stay !== mine) return
      const exact = (from + Math.max(0, now - begin) / 1000 + tolerance) * fps
      const next = now - changed > 1000 / fps - 4 ? shown + 1 : shown
      const frame = Math.min(Math.abs(exact - next - .5) < .75 ? next : Math.floor(exact), frames - 1)
      if (frame !== shown) {
        shown = frame
        changed = now
        // The page after this one may come a moment later, and nothing would show in between.
        const isLeaving = frame / fps >= end - tolerance && frame / fps < end + 2.5 / fps
        mine.drawing = isLeaving ? null : drawIn(span, frame / fps, mine)
        try { await mine.drawing } catch (error) { return mine.trouble = { error } }
      }
      requestAnimationFrame(step)
    }
    requestAnimationFrame(step)
    if (from >= start - tolerance) return
    setHidden(true)
    return calls.draw(skip)
  }

  // Always `window.scene`, since a page can have a variable `scene` of its own.
  const calls = {
    async isReady() {
      if (!Object.hasOwn(window, 'scene') || !window.scene || document.readyState !== 'complete') return false
      await Promise.allSettled([...document.fonts].map(font => font.load()))
      await document.fonts.ready
      return true
    },
    controls() {
      const { controls = [] } = window.scene
      return JSON.stringify(Array.isArray(controls) ? controls.filter(control => control?.name !== 'captions') : controls)
    },
    async set(name, value) {
      await window.scene.set?.(name, value)
    },
    async quality(q) {
      await window.scene.quality?.(q)
    },
    async draw(t) {
      moveAnimations(t)
      await window.scene.draw?.(t)
      const waits = [...footage.keys()].some(isComing)
      await arrivals()
      if (waits) {
        await window.scene.draw?.(t)
        await arrivals()
      }
      moveNewAnimations(t)
      for (const canvas of copies.keys()) copyCanvas(canvas)
    },
    // `since` is the time of the clock at which the page was at `t`, when it plays on from there.
    async place(t, span, since) {
      const { drawing } = stay
      const mine = stay = {}
      await Promise.allSettled([drawing])
      await (since === null ? drawIn(span, t, mine) : playOn(span, t, since, mine))
    },
    // Fails with what went wrong since the page plays, and does not end when the page hangs.
    async follow() {
      await stay.drawing
      if (stay.trouble) throw stay.trouble.error
    },
    // Only the app's own page has them.
    things() {
      return JSON.stringify(window.scene.things())
    },
    control(x, y) {
      return document.elementFromPoint(x, y)?.closest('[data-control]')?.dataset.control ?? null
    }
  }

  // Kept until they end. Otherwise WebKit throws away a call that waits for something that never comes, and says so in
  // words nobody understands, before its time is up.
  const running = new Set()
  Object.defineProperty(window, '__nitrate', {
    value: (name, ...values) => {
      const call = (async () => {
        try {
          return await calls[name](...values)
        } catch (error) {
          throw told(error)
        } finally {
          running.delete(call)
        }
      })()
      running.add(call)
      return call
    }
  })
}
