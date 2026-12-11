# How Achievements Enabler works

These notes come from disassembling `hoi4.exe` 1.20.1.0 and 1.20.2.0 (Steam, x64). Addresses are RVAs; function names are descriptive, because the exe has no symbols.

## The achievement gate in the exe

An achievements manager object holds a few byte flags:

| Offset | Meaning | Set by |
|---|---|---|
| `+0xA0` | Must be 0 for achievements to be checked | Initialised to 0 |
| `+0xA1` | **Save OK** | `true` on a new game; on save load, `save owner == current user` |
| `+0xA2` | **Checksum OK** | Once at startup: `computed checksum == vanilla checksum` |
| `+0xA3` | `debug_achievements` mode | The `debug_achievements` console command |

`IsAchievementsOk()` is, in effect:

```cpp
bool IsAchievementsOk() {
    if (debugAchievements)                   // +0xA3
        return true;
    return saveOk && checksumOk              // +0xA1, +0xA2
        && !g_debugFlag1 && !g_debugFlag2;   // see below
}
```

The same check is also inlined in several other functions, including the periodic update that evaluates achievements.

- `g_debugFlag1` is set by the `-debug` launch option and cleared by `-nofilewatcher`.
- `g_debugFlag2` is set by `-debug` and toggled by the `debug` console command.

When the gate is open, the update loop evaluates each achievement's `possible` and `happened` blocks from `common/achievements.txt`. A completed achievement is sent to the Steam achievement interface, unless `debug_achievements` mode (`+0xA3`) is on: then it only shows a popup.

The exe has no separate ironman check. Ironman, difficulty, start date and game rules are all requirements in `common/achievements.txt`.

## Patch 1: checksum

At startup the game compares the checksum of the loaded game files with a vanilla checksum built into the exe, and passes the result to the setter for `+0xA2`.

```
lea   rcx, [vanilla_checksum]     ; 32-char hex string
call  strcmp
test  eax, eax
sete  bl                          ; 0F 94 C3  ->  B3 01 90   (mov bl,1 ; nop)
call  GetAchievementsManager
movzx edx, bl
mov   rcx, rax
call  SetChecksumOk               ; writes [rbx+0A2h]
mov   [rdi+3A1h], bl
```

Search pattern used by the script:

```
48 8D 0D ?? ?? ?? ?? E8 ?? ?? ?? ?? 85 C0 0F 94 C3 E8 ?? ?? ?? ?? 0F B6 D3 48 8B C8 E8 ?? ?? ?? ?? 88 9F ?? ?? ?? ??
```

Before patching, the script also checks that the `lea` points at a 32-character lowercase hex string.

This only changes the "achievements OK" flag. The checksum that multiplayer compares between players isn't touched, so players still need identical mod lists.

## Patch 2: save owner

When a save is loaded, a function compares the owner token stored in the save with the current user's token. The result goes to `+0xA1`. The constant string `I_am_such_a_cheater` sits right next to this check, which makes it easy to find. The game's message for a failed check is `Save game belongs to another user or is edited`.

```
cmp   r8, [rsp+50h]     ; lengths equal?
je    +4                ; 74 04  ->  EB 09   (jmp straight to "mov al,1")
xor   al, al
jmp   store
test  r8, r8
jne   compare
mov   al, 1             ; <- patched jump lands here
jmp   store
compare:
call  memcmp
test  eax, eax
sete  al
store:
mov   [rdi+0A1h], al
```

Search pattern:

```
4C 3B 44 24 ?? 74 04 32 C0 EB 13 4D 85 C0 75 04 B0 01 EB 0A E8 ?? ?? ?? ?? 85 C0 0F 94 C0 88 87 A1 00 00 00
```

## Patched locations per version

| Game version | Original exe SHA256 | Patch 1 RVA | Patch 2 RVA | Vanilla checksum in exe | Patched exe SHA256 |
|---|---|---|---|---|---|
| 1.20.1.0 | `b6eac19f0ebf966a2bf2025c0fd1baa187468e4078ad15bcfbb712a26f65e432` | `0x1773AC` | `0x6693F4` | `0d48fd7d33d9bbebce2eb0b3afa9724a` | `9c8a3921ab18ab2cb595c9e734c08d7ba6805cd01b25d80216e44917f39b0ead` |
| 1.20.2.0 | `7c0be4eabf7dff4b9f0196850587325668f383180ae27a6d50623ce307683ecf` | `0x1775CC` | `0x6698D4` | `b1f578554ccf697a2394c092f9071ca0` | `fa45d6394d6962aabac99fe9acca44439eb503c3d12cfcd4fbaa6339a35b7492` |

In total, 5 bytes change: 3 for patch 1 and 2 for patch 2.

## Approaches not used

- **Making `IsAchievementsOk()` always return true.** The same check is inlined in several other places, so patching the function alone isn't enough.
- **Setting the `+0xA3` flag.** That is `debug_achievements` mode, which skips the Steam call and only shows popups.
- **Patching the debug flags.** They are read in hundreds of places. Debug mode still turns achievements off, which is documented as a limitation.

## The mod

The script reads the game's own `common/achievements.txt` and removes these lines when they appear directly inside an achievement's `possible = { }` block:

```
is_ironman = yes
difficulty > N
has_start_date < 1936.01.02
has_any_custom_difficulty_setting = no
game_rules_allow_achievements = yes
```

Everything else is kept, including country tags, DLC requirements and the two achievements that require a 1939 start. Because the file is generated from the installed game, it stays correct after updates that add or change achievements. Just run `Install.cmd` again.

## Safety checks in the script

- Each original pattern must match exactly once, and the patched pattern must not match at all. Otherwise the script stops without changing anything.
- Patch 1's `lea` target must be a 32-character hex string.
- The patched bytes are checked in memory before the file is written. The new exe is written to a temporary file and then moved over `hoi4.exe`.
- A backup is saved as `hoi4.exe.achievements_backup`.
- `-Restore` only copies the backup back if patching the backup in memory gives exactly the current exe. A backup from another game version is never restored.
- The script refuses to patch or restore while the game is running.

## Multiplayer

The save and checksum flags are only written in the three places above: startup checksum, new game and save load. There is also a host-only network command, `CSetAchievementsOK` ("only the host can change achievement settings"). It doesn't call these setters, and its exact role hasn't been worked out. Players have confirmed that achievements unlock in multiplayer on 1.20.2.

## When a game update breaks the patterns

1. Run `AchievementsEnabler.ps1 -Check` to see which patch no longer matches.
2. **Patch 1:** find the string reference to a 32-char hex checksum followed by `call; test eax,eax; sete bl`. The next call into the achievements manager is a setter ending in `mov [rbx+0A2h], dil`.
3. **Patch 2:** find code that references `I_am_such_a_cheater`. The same function starts with `mov byte ptr [rcx+0A1h], 1` and ends by storing a string-compare result to `[rdi+0A1h]`.
4. **Sanity check:** the assert string `pAchievementsManager->IsAchievementsOk() == IsValid` leads to code that calls `IsAchievementsOk()`. Confirm that it still checks `+0xA3`, `+0xA1`, `+0xA2` and the two debug flags.
5. Update `Original` and `Patched` in `$Patches` in `AchievementsEnabler.ps1`, test on a copy with `-ExePath <copy> -SkipMod`, and add the new version to the table above.

## Publishing a new version

1. Raise `$ToolVersion` in `AchievementsEnabler.ps1` and push.
2. On GitHub, open **Releases > Draft a new release**. Create a new tag such as `v1.2.0` and publish.
3. The **Release ZIP** workflow (`.github/workflows/release.yml`) builds `AchievementsEnabler.zip` from that tag and attaches it to the release within a minute or two. Don't attach a ZIP by hand.

The README's download link always points to the `AchievementsEnabler.zip` of the latest release.
