<p align="center">
  <img src="art/hero.webp" alt="Arc Mod Mod: a mod, of a mod, of a browser. For people who loved a browser so much they couldn’t leave it alone." width="100%">
</p>

<br>

<h3 align="center">Dear internet,</h3>

<p align="center">
Once upon a time there was a browser with a sidebar, and it had <i>feelings</i>.<br>
Then somebody lovely made a mod of it, so it could live on your Mac, no account required.<br>
Then we made a mod of <i>that</i>.
</p>

<p align="center">
We could have stopped. We’d like that noted.
</p>

<br>

<h2 align="center">Meet your <i>new old browser</i></h2>

```bash
curl -fsSL https://github.com/Jotspot/arcmodmod/releases/latest/download/install.sh | bash
```

<p align="center">
One line. No dragging, no “app is damaged,” no forms.<br>
<sub>For Macs with Apple Silicon. It sits <i>next to</i> your Arc and never touches it.</sub>
</p>

> [!NOTE]
> **We’re still tying the ribbon.** v1.0.0 isn’t out yet, so for now that line will tell you, politely, that there’s nothing there.

<br>

<table>
<tr>
<td width="50%" valign="top">
<img src="art/tidy.webp" alt="Forty tabs. Now three.">
<h3>Tidy, by your own robot</h3>
Tidy Tabs, tidier titles, Ask on Page, Instant Links and Browse for Me are back. They run on the Claude Code, Codex or Antigravity <i>you</i> already have. All off until you say so.
</td>
<td width="50%" valign="top">
<img src="art/peek.webp" alt="Know before you go.">
<h3>Five seconds, saved</h3>
Hold Shift over a link and get the gist before you commit. Tabs are a relationship. Take it slow.
</td>
</tr>
<tr>
<td width="50%" valign="top">
<img src="art/media.webp" alt="Movie night is back on.">
<h3>Popcorn-ready</h3>
Netflix and Spotify play in a tab, through Safari’s engine. Any other site can swap engines too, from the View menu.
</td>
<td width="50%" valign="top">
<img src="art/you.webp" alt="No account. Just you.">
<h3>A card with your name on it</h3>
The welcome, the music, the member card. All here, all on your Mac. Shuffle it until it feels like you.
</td>
</tr>
</table>

<br>

<h2 align="center">The <i>little</i> things</h2>

<p align="center">(They were never little.)</p>

- **Your picture, as the icon.** Your dog belongs in the Dock.
- **Extension icons at their proper size.** You may not notice. We noticed.
- **Calendar previews in the right colors,** with your next meeting one hover away.
- **Claude and Gemini in the Command Bar.** Type, Tab, ask.
- **Moving in is easy.** Bring your things from Arc, Dia, Zen, Helium and friends.

<br>

<h2 align="center">Questions, <i>asked gently</i></h2>

<details>
<summary><b>Is this made by The Browser Company?</b></summary>
<br>
No! We’re fans with a compiler. Arc Mod Mod isn’t affiliated with or endorsed by The Browser Company of New York. Arc and its name are theirs.
</details>

<details>
<summary><b>So what exactly am I installing?</b></summary>
<br>
<a href="https://github.com/CryogenicPlanet/arc">ArcMod</a>, straight from its own release, plus our changes on top. The installer checks both downloads against known checksums, and checks the finished app before it replaces anything. The app you had goes to the Trash, not into the void. <a href="site/install-addon.sh">Read the whole script</a>; it’s friendly.
</details>

<details>
<summary><b>Why is my Mac asking about “Arc Safe Storage”?</b></summary>
<br>
That’s the key to your cookies and passwords. Choose <b>Always Allow</b>. It asks again after each update, because we don’t have a fancy Apple certificate, and your Mac is right to be careful.
</details>

<details>
<summary><b>How do updates work?</b></summary>
<br>
A little <b>Update to…</b> appears in the ArcMod menu. Click it, keep browsing while it downloads, and your windows and tabs come back on the other side. Security fixes for the engine come from ArcMod’s releases, and reach you once we’ve tested them and put out our own.
</details>

<details>
<summary><b>Where does my data go?</b></summary>
<br>
There’s no account, and we don’t run a server to send it to. If you turn on the AI features, the pages and tabs they work on go to the agent you picked, under your own account with it.
</details>

<details>
<summary><b>I’d like to look under the hood.</b></summary>
<br>
Please do. The tweaks are in <a href="mods/local"><code>mods/local</code></a>, the patches in <a href="tools/patch-local-mode.ts"><code>tools/patch-local-mode.ts</code></a>, and how a release is made in <a href="notes/releasing-tweaks.md"><code>notes/releasing-tweaks.md</code></a>.
</details>

<br>

<h2 align="center">With <i>love</i> to</h2>

<p align="center">
<a href="https://github.com/CryogenicPlanet/arc">ArcMod</a> and everyone who works on it, for doing the truly hard part.<br>
<a href="https://github.com/crabrowser/cra">Cra</a>, for showing the way to movie night.<br>
And the people who made Arc. You made software people write letters about.
</p>

<br>

<p align="center">
  <img src="art/end.webp" alt="See you on the internet." width="100%">
</p>

<p align="center"><sub>Made with care, and far too many tabs. <a href="LICENSE">MIT</a> for our part, <a href="NOTICE.md">not for Arc</a>. A fan project, not affiliated with The Browser Company of New York.</sub></p>
