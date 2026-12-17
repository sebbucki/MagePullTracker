# Mage Pull Tracker

I started building MPT while leveling my mage in **World of Warcraft Forever**. I wanted to know how much XP I got from each pull and how many more pulls it would take to ding.

At 59, I pulled 13 mobs in Hearthglen and earned **3,648 XP in 44 seconds**. At my recent average of 2,224 XP per pull, I had about **32 pulls left to 60**.

![Level 59 pull summary and leveling panel showing XP per pull, XP per hour and estimated pulls to 60](https://raw.githubusercontent.com/sebbucki/my-website-files/main/MPT-Leveling.gif)

## Getting started

Install **Mage Pull Tracker** through CurseForge or extract the release ZIP into your Forever client's `Interface/AddOns` folder. For a manual install, check that the file path ends in `Interface/AddOns/MagePullTracker/MagePullTracker.toc`.

Turn on **enemy nameplates** and type `/mpt` to preview the displays.

- **Leveling** tracks XP per pull, XP per hour, time to level and gold per hour.
- **Casts left** shows how many more casts your mana can cover, right on your action buttons or on a separate bar.
- **Range** shows your target's distance and counts mobs fighting you in Arcane Explosion range. Only visible nameplates count.
- **Hits and misses** shows the results of your last cast. Markers flash above mobs you missed. The range counter updates as the pack moves.

Forever doesn't give addons a combat log, so MPT estimates hits from nameplate activity. Resists and damage from other players can count as hits.

## Commands

| Command | What it does |
| --- | --- |
| `/mpt` | Open settings and previews |
| `/mpt pulls` | Review your last 10 pulls, including XP, duration and results by spell |
| `/mpt unlock` | Move the displays |
| `/mpt lock` | Lock the displays in place |
| `/mpt range` | Open target distance settings |

## Credits and license

Developed by **Sebbucki** with AI assistance. MPT began as a personal fork of [Mage Range by neshanesh](https://www.curseforge.com/wow/addons/mage-range), which informed the rewritten range engine.

All rights reserved. See [LICENSE.txt](LICENSE.txt) for permissions, credits and third-party notices.
