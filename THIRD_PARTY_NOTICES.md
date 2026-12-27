# Third-party notices

## Cra

In `mods/local/SafariStreaming.m`, the list of streaming services, which cookies go along to Safari's engine and how a
refused license is recognized follow Cra (https://github.com/crabrowser/cra; `ProtectedMedia.swift` and
`ProtectedVideos.swift`), licensed under MIT:

> MIT License
>
> Copyright (c) 2026 Victor Kildahl
>
> Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated
> documentation files (the "Software"), to deal in the Software without restriction, including without limitation the
> rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit
> persons to whom the Software is furnished to do so, subject to the following conditions:
>
> The above copyright notice and this permission notice shall be included in all copies or substantial portions of the
> Software.
>
> THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE
> WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR
> COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
> OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

## Wikipedia

The page in the picture for Agents in Settings → Max (`mods/local/AgentsPage.h`) is Wikipedia's article
[The Great Wave off Kanagawa](https://en.wikipedia.org/wiki/The_Great_Wave_off_Kanagawa), made small and cropped. Its text is by Wikipedia's
editors, under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). Hokusai's print is in the public domain.

## Yab

The agent's face in `agents/window/face.mjs`, `agents/page/show.mjs` and `agents/styles/agent.css` and `mods/local/AgentSidebar.m` (the drawing and
its motion), the look of the chat (`agents/styles/sidebar.css`: its head, bubbles, field and glass) and of a task's folder, and the way `agents/providers/agy.mjs` limits what Antigravity can do, follow
Yab (`AgentFace.swift`, `FaceLayer.swift`, `ChatColumn.swift`, `ChatComposer.swift`, `ChatMotion.swift`, `AgentFolders.swift` and `GeminiRunner.swift`). They were rewritten in JavaScript,
CSS and Objective-C and changed. Yab is licensed under the Apache License 2.0; [a copy is here](agents/LICENSE-Apache-2.0.txt).

The reader is Yab's too: `mods/local/ReaderPage.swift` (how it finds the article, how it looks and how it comes and goes) and `mods/local/ReaderThemes.swift` (its six themes)
are Yab's files, Copyright 2026 Serafim Korablev, under the same license. Each says at its top what was changed.
