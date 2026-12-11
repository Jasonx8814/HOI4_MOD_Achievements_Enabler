# Achievements Enabler for Hearts of Iron IV

Earn Steam achievements in Hearts of Iron IV **with mods, without ironman, on any difficulty, with any game rules and any start date**, in single player and multiplayer.

Play the way you like, with your favourite mods, and still get the achievement when you pull off a historic run. One double-click installs it, one double-click removes it, and your original files are always backed up.

### [⬇ Download AchievementsEnabler.zip](https://github.com/Jasonx8814/HOI4_MOD_Achievements_Enabler/releases/latest/download/AchievementsEnabler.zip)

Windows, Steam version of HoI4. Extract the ZIP and double-click `Install.cmd`.

Without Achievements Enabler, HoI4 turns achievements off when you:
- use any mod that changes gameplay files (the game checksum no longer matches vanilla);
- play without ironman;
- play below Regular difficulty or use custom difficulty settings;
- change game rules;
- start in 1939;
- load a save the game thinks belongs to another user or was edited.

With it, none of these turn achievements off. Each achievement's actual goal stays the same: play as the right country, own the right DLC, and do what the achievement says.

**Status:** tested on HoI4 1.20.1.0 and 1.20.2.0 (Steam, Windows). Players have confirmed it works in multiplayer.

A launcher mod alone can't do this, because the "your game is modded" check is inside `hoi4.exe`. So Achievements Enabler has two parts:
1. **A small patch to `hoi4.exe` (5 bytes).** A backup of the original is saved next to it.
   - The game compares its checksum with the vanilla checksum built into the exe. The patch makes that check always pass, so mods no longer turn achievements off.
   - When you load a save, the game checks that it belongs to you and wasn't edited ("Save game belongs to another user or is edited"). The patch makes that check always pass.
2. **The "Achievements Enabler" mod**, generated from your own game's `common/achievements.txt`. It removes these requirements from every achievement:
   ```
   is_ironman = yes
   difficulty > 1
   has_start_date < 1936.01.02
   has_any_custom_difficulty_setting = no
   game_rules_allow_achievements = yes
   ```
This repository contains no Paradox files. The script patches and reads your own copy of the game.

## Install

1. Download [AchievementsEnabler.zip](https://github.com/Jasonx8814/HOI4_MOD_Achievements_Enabler/releases/latest/download/AchievementsEnabler.zip) (all versions are under **Releases** on the right side of this page).
2. Extract it into any folder, for example your Desktop. Don't copy anything into the game folder yourself.
3. Close the game and the Paradox launcher.
4. Click `Install.cmd`.
5. In the Paradox launcher, add **Achievements Enabler** to the playset you play with.

The script finds the game through Steam, backs up `hoi4.exe`, patches it, and creates the mod in `Documents\Paradox Interactive\Hearts of Iron IV\mod` with the right path for your PC.

## After every game update

Steam replaces `hoi4.exe` on every update, which removes the patch. **Run `Install.cmd` again.** It re-patches the new exe and rebuilds the mod from the new `achievements.txt`.

If an update changes the code the patch looks for, the script stops and leaves the exe untouched instead of guessing.

## Multiplayer

- All players need the same game version and the same mod list, including Achievements Enabler, because the mod changes the game checksum.
- Achievements are checked and awarded to each player separately. Everyone who wants achievements runs `Install.cmd` on their own PC. A player who only has the mod, without the exe patch, won't get any.
- Have the host install it too.

## Upgrading from "Achievements Anywhere"

Version 1.0.0 was called Achievements Anywhere. Run the new `Install.cmd`: it removes the old mod and installs Achievements Enabler. Then, in the launcher, remove the old mod from your playset if it's still listed and add **Achievements Enabler**.

## Uninstall

Double-click `Restore.cmd`. It puts the original `hoi4.exe` back and removes the mod.

Or in Steam: **Hearts of Iron IV > Properties > Installed Files > Verify integrity of game files**, then delete the mod from `Documents\Paradox Interactive\Hearts of Iron IV\mod`.
