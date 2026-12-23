# Third-party code

The hologram mode in OrbitMap.qml and ScopeView.qml is adapted from Asteroid Radar (Omarchy plugin
mechurisr.asteroid-radar, Panel.qml / Model.js) and follows the hologram look used by Solar Scope. Adapted elements:

- **Palette:** dark hologram primary text #8eeeff, accent #e8fdff (HOLO pill text) and glow #3fd8ff, with content
  opacity 0.88 x flicker; light hologram text #07586e, darkened from Asteroid Radar's light cyan #0a6f8a so the text
  stays readable (contrast at least 4.5:1) after the 0.88 opacity.
- **HOLO pill:** the always-visible header toggle (glowing fill and border when on, dim outline when off).
- **Scanlines:** 1 px lines every 3 px over the whole view (dark rgba(0,0,0,0.22), light rgba(10,111,138,0.06)).
- **Shine sweep:** a soft 90 px gradient band moving down the view over 1500 ms.
- **Flicker:** a short brightness dip (1 -> 0.45 -> 0.95 -> 0.65 -> 1, 260 ms).
- **Effect timer:** first run after 3000 ms, then every 4000-9000 ms, 35% chance of a flicker, otherwise a sweep;
  runs only while the panel is open and hologram mode is on.
- **MultiEffect glow on the orbit map:** shadow colour #3fd8ff, shadowBlur 0.7, blurMax 20, brightness 0.08.

MIT License

Copyright (c) 2026 chanwook lee


Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
