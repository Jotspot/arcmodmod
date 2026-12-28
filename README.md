<p align="center"><img src="art/hero.webp" width="100%" alt="Arc Mod Mod. We modded the mod of the browser we wouldn’t give up. Below it, Arc’s window with Wikipedia’s page on cheese."></p>

Arc stopped getting new features. Then [ArcMod](https://github.com/CryogenicPlanet/arc) came along and got it running without an account, on an engine that still gets security fixes. We liked that so much that we started fiddling with it, and this is where the fiddling ended up.

Mostly it brings Arc Max back. The buttons are Arc’s own, still sitting in the app. The answers now come from the Claude Code, Codex or Antigravity already on your Mac.

## Install

```bash
curl -fsSL https://github.com/Jotspot/arcmodmod/releases/latest/download/install.sh | bash
```

You need a Mac with Apple Silicon. The app goes in next to Arc and leaves your Arc alone. If you already have ArcMod, it takes ArcMod’s place and keeps your data. It’s a big download the first time (about 360 MB), so there’s a spinner to keep you company:

```
⠹ Reticulating tabs… (signing it for this Mac)
```

To take it off again, quit ArcMod and run this. It lists what it found and asks first, then moves the app and everything it kept to the Trash. Your Arc isn’t touched.

```bash
curl -fsSL https://github.com/Jotspot/arcmodmod/releases/latest/download/uninstall.sh | bash
```

## Which one do I update?

**Arc Mod Mod. Never ArcMod by itself.**

They’re two projects with nearly the same name. [ArcMod](https://github.com/CryogenicPlanet/arc) is the browser. Arc Mod Mod, this one, is a set of changes on top of it. Each has its own version number, and you’ll see both in Settings.

When we update, you get our changes and the ArcMod version we tested them with, in one go. If you install ArcMod’s own update instead, it replaces the whole app and Arc Mod Mod is gone. So when Settings says a new ArcMod is out, there’s nothing to do yet: it reaches you with our next update.

To update, use the button in Settings or the ArcMod menu, or quit ArcMod and run the install line again. Your data stays.

## Bring your Arc with you

The first time it opens, you get Arc’s opening animation and then a few setup pages. If you have Arc on this Mac, one of them has a button to **import from Arc**. It copies your spaces, folders, favorites, tabs, logins, extensions, history and settings. Both browsers have to close while it copies, and your Arc isn’t changed.

Skipped it? It’s also in the menu bar, under ArcMod → Import from Arc…

If you’ve been using ArcMod for a while, know that this swaps ArcMod’s logins and history for Arc’s. What you had is saved in a folder first.

## Who invented cheese?

<img src="art/shots/cheese.webp" width="100%" alt="Typing “who invented cheese” in the Command Bar, pressing Tab for Browse for Me, and getting a page titled “Nobody Invented Cheese: It Predates History”.">

This is Browse for Me. Type a question, press Tab, and it reads the top results and writes you a page about them. Arc shipped it on iPhone. The Mac app had an unfinished one buried inside, so we dug it up and finished it. It’s a beta, and it did read six pages about cheese for this picture.

When the page is done, there’s a box under it for the next question. It goes off and searches again, reads new pages, and remembers what you asked before.

## Ask the page

<img src="art/shots/ask.webp" width="100%" alt="Ask on Page answering “where did cheese originate” on Wikipedia, with the sentence it used quoted below the answer.">

Press Command-F and ask. The answer comes with the sentence it’s based on, and Find on Page takes you there. We check each quote against the page before you see it.

## Or have it done

<img src="art/shots/agent-ask.webp" width="100%" alt="The Command-J box over Wikipedia, with this page and the one on cheese curds added to it. The question is “whats the difference between cheese and cheese curds?”">

Press Command-J and ask Claude about the page you’re on. Type @ to bring in another tab, if one page about cheese isn’t enough. Press Command-J again and the chat moves in beside the page, inside the window.

<img src="art/shots/agent-do.webp" width="100%" alt="The Command-J box over Amazon, with the pointer button turned on. It says “can you browse amazon to find the best kettle?”">

Turn on the little pointer and ask for something to be *done*. It opens tabs of its own, in a folder among your Today tabs, and gets to work: clicking, typing, comparing kettles. You can watch, take over with Command-period, and hand it back when you’ve had enough.

It only works in its own tabs and the page you gave it, and it never reads or types passwords or card numbers. If you’d rather be asked before it submits or buys anything, there’s a setting for that. It’s a beta and still being worked on, off until you turn on Agents in Settings → Max, and needs Claude Code, Codex or Antigravity. Claude Code and Antigravity have had the most testing.

The face, the chat and the folders are based on the agents in [Yab](https://github.com/yetanotherbrowser/yab), another Mac browser that’s well worth a look.

## Peek first

<img align="right" src="art/shots/preview.webp" width="300" alt="A preview over a search result for cheese, with a picture and a short summary.">

Hold Shift over a link and you get a picture and a few lines about what’s behind it.

Google Calendar has a preview too. Hover over it in your sidebar to see what’s next, in your calendars’ own colors.

Neither one opens a tab, which is good news if you’re the sort of person who has ninety.

<br clear="right">

## The whole Max page

It’s in Settings, where it always was. Everything that asks an agent starts switched off. You choose which agent goes first, and if it can’t answer, the next one gets a go.

<p align="center"><img src="art/shots/max.webp" width="620" alt="The Max settings page from top to bottom: Tidy Tabs, Instant Links, Ask on Page, 5-Second Previews, Tidy Tab Titles, Tidy Downloads, ChatGPT, Claude and Gemini in the Command Bar, Browse for Me, Agents, and the order of the agents."></p>

## Notes, Easels and Boosts

<img src="art/shots/library.webp" width="100%" alt="Arc’s Library, with a note called “Weekend plans” and three Easels in the list, and the note open beside it. It says “Farmers market, then the park”.">

They’re back, in Arc’s own editors. They used to live on Arc’s servers, under your account. Now they’re files on your Mac, and there’s no account.

Make a note or an Easel from the + menu, and find them again in the Library. Right-click a picture on a page and choose Capture Image to put it in an Easel. Boosts are in the + menu too.

A few things didn’t make it. The share buttons in notes and Easels don’t do anything yet, there’s no Boost Gallery, and Easels or Boosts you made with Arc stay on its servers. Deleting a note deletes it for good.

## Just the article

Press Option-Command-R and the page around the article goes away: no banners, no sidebar, no “you might also like”. Pick one of six themes, and change the font, size and spacing from the icon in the address bar. Esc brings the page back as it was. It can’t read what a paywall is holding back.

The reader is [Yab](https://github.com/yetanotherbrowser/yab)’s, and it’s lovely.

## When the Wi-Fi is bad

There’s a low data mode, for trains, hotels and phone hotspots. Low skips ads, trackers and web fonts. Ultra low skips pictures and video too. None of it gets downloaded, and the address bar keeps a rough count of what you saved.

## You still get a card

<img align="left" src="art/shots/card.webp" width="250" alt="A red and cream member card made out to Arc Mod Mod, Ancient Spy.">

The welcome is back, music included, and so is the member card. Put any name you like on it. Roll the dice for a new design.

Then press the share button under it. The card picks itself up, turns over and waits for you to poke it. Copy it, save it, send it, or drag it straight into a chat.

Ours says Ancient Spy. We don’t know why either.

<br clear="left">

## And some smaller stuff

<img src="art/shots/settings.webp" width="100%" alt="The ArcMod tab in Settings, with a purple banner covered in tools and switches for the sidebar badge, the menu, the app icon and the app’s name.">

Extension icons were being drawn a bit too small, so we fixed that. The site settings menu now scrolls when it’s taller than your screen. You can use any picture as the app icon, and import from Dia, Zen, Helium and Yab as well as the usual browsers. If Gemini keeps opening with the wrong Google account, Settings → Links has a button for that, app by app. Arc’s old help links go to the Internet Archive’s copies, since the pages themselves stopped working here. If you switch windows while a video is playing, it follows you in a little window. Netflix and Spotify can play in a normal tab or through Safari’s engine, which was ArcMod’s work, and you can choose for each of them in Settings → ArcMod; we added a menu item that moves any other site over too.

## Things you might ask

**Is this from The Browser Company?** No. It’s a fan project with no connection to them. Arc, its name and its design are theirs.

**What does that install line do?** It downloads ArcMod from ArcMod’s own release, adds our changes, checks everything against known checksums and signs the result on your Mac. Your old copy goes to the Trash. [The script is here](site/install-addon.sh) if you’d like to read it before running it, which is a good habit.

**Why does my Mac ask about “Arc Safe Storage”?** That’s the Keychain item that unlocks your cookies and saved logins. Choose Always Allow. You’ll be asked again after every update, because we don’t have a paid Apple certificate.

**Can it update by itself?** Yes. Both projects are checked once a day, and a switch in Settings → ArcMod installs our updates when you quit. ArcMod’s security fixes come through us too, after we’ve tried our changes on them, so there can be a delay.

**How do I get rid of it?** With [the uninstall line](#install), right under the install one.

**Who sees my pages?** We don’t run a server. With an AI feature on, the page or tabs it works on go to the agent you picked, through your own account.

**Can I poke around in it?** Yes. Most of it is in [`mods/local`](mods/local), and [this page](notes/releasing-tweaks.md) explains how releases are made.

## Thanks

To [ArcMod](https://github.com/CryogenicPlanet/arc), which did the hard part, and to [Cra](https://github.com/crabrowser/cra), which worked out how to play protected video. To [Yab](https://github.com/yetanotherbrowser/yab), whose agents ours are based on and whose reader we use ([what we used](THIRD_PARTY_NOTICES.md#yab)). To everyone who made Arc: we miss you, and we’re sorry about your banner.

<p align="center"><img src="art/end.webp" width="100%" alt="Thanks for reading. Have some cheese."></p>

<sub>Our code is [MIT](LICENSE). [Arc isn’t ours to license](NOTICE.md).</sub>
