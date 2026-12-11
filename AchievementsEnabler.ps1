<#
.SYNOPSIS
    Achievements Enabler for Hearts of Iron IV: earn Steam achievements with mods,
    outside ironman, on any difficulty, with any game rules and start date.

.DESCRIPTION
    A launcher mod can't do this alone: the "modded game" check is in hoi4.exe.
    So this script does two things:

    1. Patches hoi4.exe (two small byte changes, a backup is kept next to it):
       - a game whose checksum differs from vanilla (any gameplay mod) still counts
         as "achievements OK";
       - loading a save that was made by another Steam user, or while achievements
         were off ("I_am_such_a_cheater" saves), no longer turns achievements off.

    2. Installs the "Achievements Enabler" mod: a copy of the game's own
       common/achievements.txt with these requirements removed from every
       achievement's "possible" block:
           is_ironman = yes
           difficulty > 1
           has_start_date < 1936.01.02
           has_any_custom_difficulty_setting = no
           game_rules_allow_achievements = yes
       What each achievement asks you to actually do (play as X, own DLC Y,
       conquer Z...) is left untouched.

    Run it again after every HoI4 update: Steam replaces hoi4.exe and may add
    achievements. The script refuses to touch an exe it doesn't recognise.

.PARAMETER Check
    Only report what state the exe and the mod are in. Changes nothing.

.PARAMETER Restore
    Put the original hoi4.exe back and remove the mod.

.PARAMETER GameDir
    HoI4 install folder. Found through Steam automatically when omitted.

.PARAMETER ExePath
    Patch this exe instead of <GameDir>\hoi4.exe (used for testing on a copy).

.PARAMETER SkipMod
    Only patch the exe; don't install the mod.
#>
[CmdletBinding()]
param(
    [switch]$Check,
    [switch]$Restore,
    [string]$GameDir,
    [string]$ExePath,
    [switch]$SkipMod
)

$ErrorActionPreference = 'Stop'
$ToolVersion = '1.1.0'
$ModName   = 'Achievements Enabler'
$ModFolder = 'achievements_enabler'
$BackupSuffix = '.achievements_backup'

# --------------------------------------------------------------------------------------------
# Byte patches for hoi4.exe (x64). '??' = any byte. Each "Original" must match exactly once.
# Tested on HoI4 1.20.1.0 and 1.20.2.0 (Steam). See docs/HOW_IT_WORKS.md.
# --------------------------------------------------------------------------------------------
$Patches = @(
    @{
        Name     = 'Modded game keeps achievements (checksum check)'
        # lea rcx,[vanilla_checksum] / call strcmp / test eax,eax / sete bl  ->  mov bl,1 ; nop
        # bl is passed to AchievementsManager::SetChecksumOk(bl)
        Original = '48 8D 0D ?? ?? ?? ?? E8 ?? ?? ?? ?? 85 C0 0F 94 C3 E8 ?? ?? ?? ?? 0F B6 D3 48 8B C8 E8 ?? ?? ?? ?? 88 9F ?? ?? ?? ??'
        Patched  = '48 8D 0D ?? ?? ?? ?? E8 ?? ?? ?? ?? 85 C0 B3 01 90 E8 ?? ?? ?? ?? 0F B6 D3 48 8B C8 E8 ?? ?? ?? ?? 88 9F ?? ?? ?? ??'
        ChecksumLea = $true
    },
    @{
        Name     = 'Any save keeps achievements (save owner check)'
        # compares the save's owner token with the current Steam user; result -> manager+0xA1.
        # je +4  ->  jmp +9 (straight to "mov al,1")
        Original = '4C 3B 44 24 ?? 74 04 32 C0 EB 13 4D 85 C0 75 04 B0 01 EB 0A E8 ?? ?? ?? ?? 85 C0 0F 94 C0 88 87 A1 00 00 00'
        Patched  = '4C 3B 44 24 ?? EB 09 32 C0 EB 13 4D 85 C0 75 04 B0 01 EB 0A E8 ?? ?? ?? ?? 85 C0 0F 94 C0 88 87 A1 00 00 00'
        ChecksumLea = $false
    }
)

# Lines removed from the top level of each achievement's possible = { } block.
$StripPatterns = [ordered]@{
    'ironman'           = '^is_ironman\s*=\s*yes$'
    'difficulty'        = '^difficulty\s*[<>=]+\s*\d+$'
    '1936 start'        = '^has_start_date\s*<\s*1936\.01\.02$'
    'custom difficulty' = '^has_any_custom_difficulty_setting\s*=\s*no$'
    'game rules'        = '^game_rules_allow_achievements\s*=\s*yes$'
}

Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
public static class AaBytes {
    public static int[] Parse(string pattern) {
        string[] parts = pattern.Split(new char[] { ' ' }, StringSplitOptions.RemoveEmptyEntries);
        int[] result = new int[parts.Length];
        for (int i = 0; i < parts.Length; i++)
            result[i] = parts[i] == "??" ? -1 : Convert.ToInt32(parts[i], 16);
        return result;
    }
    public static int[] Find(byte[] data, string pattern) {
        int[] p = Parse(pattern);
        List<int> hits = new List<int>();
        byte first = (byte)p[0];
        int last = data.Length - p.Length;
        int i = Array.IndexOf(data, first, 0);
        while (i >= 0 && i <= last) {
            bool ok = true;
            for (int j = 1; j < p.Length; j++) {
                if (p[j] >= 0 && data[i + j] != p[j]) { ok = false; break; }
            }
            if (ok) hits.Add(i);
            if (i + 1 > last) break;
            i = Array.IndexOf(data, first, i + 1);
        }
        return hits.ToArray();
    }
    // Writes the fixed bytes of 'pattern' into data at offset.
    public static void Write(byte[] data, int offset, string pattern) {
        int[] p = Parse(pattern);
        for (int j = 0; j < p.Length; j++) if (p[j] >= 0) data[offset + j] = (byte)p[j];
    }
    static long OffToRva(byte[] d, long off) {
        int pe = BitConverter.ToInt32(d, 0x3c);
        int n = BitConverter.ToUInt16(d, pe + 6);
        int sec = pe + 24 + BitConverter.ToUInt16(d, pe + 20);
        for (int i = 0; i < n; i++, sec += 40) {
            long va = BitConverter.ToUInt32(d, sec + 12), rawSize = BitConverter.ToUInt32(d, sec + 16), raw = BitConverter.ToUInt32(d, sec + 20);
            if (off >= raw && off < raw + rawSize) return off - raw + va;
        }
        return -1;
    }
    static long RvaToOff(byte[] d, long rva) {
        int pe = BitConverter.ToInt32(d, 0x3c);
        int n = BitConverter.ToUInt16(d, pe + 6);
        int sec = pe + 24 + BitConverter.ToUInt16(d, pe + 20);
        for (int i = 0; i < n; i++, sec += 40) {
            long va = BitConverter.ToUInt32(d, sec + 12), rawSize = BitConverter.ToUInt32(d, sec + 16), raw = BitConverter.ToUInt32(d, sec + 20);
            if (rva >= va && rva < va + rawSize) return rva - va + raw;
        }
        return -1;
    }
    // For "lea reg,[rip+disp32]" at offset: the C string it points at (or null).
    public static string LeaString(byte[] d, int offset, int max) {
        long rva = OffToRva(d, offset);
        if (rva < 0) return null;
        long target = rva + 7 + BitConverter.ToInt32(d, offset + 3);
        long o = RvaToOff(d, target);
        if (o < 0) return null;
        int len = 0;
        while (len < max && o + len < d.Length && d[o + len] != 0) len++;
        return System.Text.Encoding.ASCII.GetString(d, (int)o, len);
    }
}
'@

function Write-Step([string]$Text) { Write-Host "==> $Text" -ForegroundColor Cyan }
function Write-Ok([string]$Text)   { Write-Host "    $Text" -ForegroundColor Green }
function Write-Note([string]$Text) { Write-Host "    $Text" -ForegroundColor Yellow }

function Find-GameDir {
    $steamRoots = @()
    foreach ($key in 'HKCU:\Software\Valve\Steam', 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam', 'HKLM:\SOFTWARE\Valve\Steam') {
        try {
            $item = Get-ItemProperty -Path $key -ErrorAction Stop
            foreach ($name in 'SteamPath', 'InstallPath') {
                if ($item.$name) { $steamRoots += ($item.$name -replace '/', '\') }
            }
        } catch {}
    }
    $steamRoots += "${env:ProgramFiles(x86)}\Steam"
    $libraries = @()
    foreach ($root in ($steamRoots | Select-Object -Unique)) {
        $vdf = Join-Path $root 'steamapps\libraryfolders.vdf'
        if (Test-Path $vdf) {
            foreach ($m in [regex]::Matches((Get-Content $vdf -Raw), '"path"\s*"([^"]+)"')) {
                $libraries += ($m.Groups[1].Value -replace '\\\\', '\')
            }
        }
        $libraries += $root
    }
    foreach ($lib in ($libraries | Select-Object -Unique)) {
        $manifest = Join-Path $lib 'steamapps\appmanifest_394360.acf'
        $dir = Join-Path $lib 'steamapps\common\Hearts of Iron IV'
        if ((Test-Path $manifest) -and (Test-Path (Join-Path $dir 'hoi4.exe'))) { return $dir }
    }
    foreach ($lib in ($libraries | Select-Object -Unique)) {
        $dir = Join-Path $lib 'steamapps\common\Hearts of Iron IV'
        if (Test-Path (Join-Path $dir 'hoi4.exe')) { return $dir }
    }
    return $null
}

# Returns 'original', 'patched' or 'unknown', plus per-patch offsets.
function Get-PatchState([byte[]]$Bytes) {
    $results = @()
    foreach ($p in $Patches) {
        $orig = [AaBytes]::Find($Bytes, $p.Original)
        $done = [AaBytes]::Find($Bytes, $p.Patched)
        $state = 'unknown'
        if ($orig.Count -eq 1 -and $done.Count -eq 0) { $state = 'original'; $offset = $orig[0] }
        elseif ($orig.Count -eq 0 -and $done.Count -eq 1) { $state = 'patched'; $offset = $done[0] }
        else { $offset = -1 }
        if ($state -eq 'original' -and $p.ChecksumLea) {
            # sanity check: the lea must point at the 32-char hex vanilla checksum
            $s = [AaBytes]::LeaString($Bytes, $offset, 64)
            if ($s -notmatch '^[0-9a-f]{32}$') { $state = 'unknown' }
        }
        $results += [pscustomobject]@{ Patch = $p; State = $state; Offset = $offset; OrigHits = $orig.Count; DoneHits = $done.Count }
    }
    $overall = 'unknown'
    if (@($results | Where-Object State -eq 'original').Count -eq $results.Count) { $overall = 'original' }
    elseif (@($results | Where-Object State -eq 'patched').Count -eq $results.Count) { $overall = 'patched' }
    elseif (@($results | Where-Object State -eq 'unknown').Count -eq 0) { $overall = 'partial' }
    return [pscustomobject]@{ Overall = $overall; Items = $results }
}

function Assert-GameClosed {
    if (Get-Process -Name hoi4 -ErrorAction SilentlyContinue) {
        throw 'Hearts of Iron IV is running. Close the game, then run this again.'
    }
}

function Get-UserDir {
    $docs = [Environment]::GetFolderPath('MyDocuments')
    return Join-Path $docs 'Paradox Interactive\Hearts of Iron IV'
}

function New-AchievementsFile([string]$SourcePath) {
    $text = [IO.File]::ReadAllText($SourcePath, (New-Object Text.UTF8Encoding($false)))
    $lines = $text -split "`r?`n"
    $out = New-Object Collections.Generic.List[string]
    $depth = 0; $inPossible = $false; $possDepth = 0
    $removed = [ordered]@{}; $blocks = 0
    foreach ($line in $lines) {
        $code = ($line -replace '#.*$', '')
        $trim = $code.Trim()
        $drop = $false
        if (-not $inPossible -and $depth -eq 1 -and $trim -match '^possible\s*=\s*\{') {
            $inPossible = $true; $possDepth = $depth + 1; $blocks++
            if ($trim -notmatch '^possible\s*=\s*\{$') {
                throw "Unexpected one-line possible block, the format changed: $line"
            }
        } elseif ($inPossible -and $depth -eq $possDepth -and $trim) {
            foreach ($label in $StripPatterns.Keys) {
                if ($trim -match $StripPatterns[$label]) { $drop = $true; $removed[$label] = 1 + [int]$removed[$label]; break }
            }
        }
        foreach ($c in $code.ToCharArray()) {
            if ($c -eq '{') { $depth++ } elseif ($c -eq '}') { $depth-- }
        }
        if ($inPossible -and $depth -lt $possDepth) { $inPossible = $false }
        if (-not $drop) { $out.Add($line) }
    }
    if ($depth -ne 0) { throw "Unbalanced braces in $SourcePath; not generating the mod." }
    if ($blocks -eq 0 -or -not $removed['ironman']) {
        throw "No 'is_ironman = yes' found in $SourcePath; the file format changed."
    }
    $header = @(
        '# Generated by Achievements Enabler from the game''s own common/achievements.txt.',
        '# Removed from every possible block: ironman, difficulty, 1936 start date,',
        '# custom difficulty and game rule requirements. Re-run AchievementsEnabler.ps1 after game updates.',
        ''
    )
    $body = ($header + $out) -join "`r`n"
    return [pscustomobject]@{ Text = $body; Blocks = $blocks; Removed = $removed }
}

function Install-Mod([string]$Game) {
    $userDir = Get-UserDir
    if (-not (Test-Path $userDir)) { throw "HoI4 user folder not found: $userDir (start the game once first)." }
    $modRoot = Join-Path $userDir 'mod'
    $modDir  = Join-Path $modRoot $ModFolder
    New-Item -ItemType Directory -Force -Path (Join-Path $modDir 'common') | Out-Null

    $gen = New-AchievementsFile (Join-Path $Game 'common\achievements.txt')
    [IO.File]::WriteAllText((Join-Path $modDir 'common\achievements.txt'), $gen.Text, (New-Object Text.UTF8Encoding($false)))

    $version = '*'
    try {
        $ls = Get-Content (Join-Path $Game 'launcher-settings.json') -Raw | ConvertFrom-Json
        $parts = $ls.rawVersion.Split('.')
        $version = "$($parts[0]).$($parts[1]).*"
    } catch {}

    $descriptor = @(
        'version="1.0"',
        'tags={',
        "`t""Utilities""",
        '}',
        "name=""$ModName""",
        "supported_version=""$version"""
    )
    $modPath = ($modDir -replace '\\', '/')
    [IO.File]::WriteAllText((Join-Path $modDir 'descriptor.mod'), (($descriptor) -join "`r`n") + "`r`n", (New-Object Text.UTF8Encoding($false)))
    [IO.File]::WriteAllText((Join-Path $modRoot "$ModFolder.mod"), (($descriptor + "path=""$modPath""") -join "`r`n") + "`r`n", (New-Object Text.UTF8Encoding($false)))

    Write-Ok "Mod written to $modDir"
    Write-Ok ("{0} achievements updated. Requirements removed: {1}" -f $gen.Blocks, (($gen.Removed.GetEnumerator() | ForEach-Object { "$($_.Key) x$($_.Value)" }) -join ', '))
    Remove-LegacyMods $modRoot
}

# Version 1.0.0 installed the mod as "Achievements Anywhere" in mod\achievements_anywhere.
$LegacyMods = @(
    @{ Folder = 'achievements_anywhere'; Name = 'Achievements Anywhere' }
)

function Remove-LegacyMods([string]$Root) {
    foreach ($legacy in $LegacyMods) {
        $file = Join-Path $Root "$($legacy.Folder).mod"
        $dir  = Join-Path $Root $legacy.Folder
        $desc = $null
        if (Test-Path $file) { $desc = $file }
        elseif (Test-Path (Join-Path $dir 'descriptor.mod')) { $desc = Join-Path $dir 'descriptor.mod' }
        if (-not $desc) { continue }
        # Only remove it if the descriptor really is ours.
        if ((Get-Content $desc -Raw) -notmatch ('name="' + [regex]::Escape($legacy.Name) + '"')) { continue }
        if (Test-Path $dir)  { Remove-Item -Recurse -Force $dir;  Write-Ok "Removed the old '$($legacy.Name)' mod: $dir" }
        if (Test-Path $file) { Remove-Item -Force $file;          Write-Ok "Removed the old '$($legacy.Name)' mod: $file" }
    }
}

function Remove-Mod {
    $modRoot = Join-Path (Get-UserDir) 'mod'
    $modDir  = Join-Path $modRoot $ModFolder
    $modFile = Join-Path $modRoot "$ModFolder.mod"
    if (Test-Path $modDir)  { Remove-Item -Recurse -Force $modDir;  Write-Ok "Removed $modDir" }
    if (Test-Path $modFile) { Remove-Item -Force $modFile;          Write-Ok "Removed $modFile" }
    Remove-LegacyMods $modRoot
}

# --------------------------------------------------------------------------------------------
if (-not $ExePath) {
    if (-not $GameDir) { $GameDir = Find-GameDir }
    if (-not $GameDir -or -not (Test-Path (Join-Path $GameDir 'hoi4.exe'))) {
        throw 'Could not find Hearts of Iron IV. Pass the install folder: -GameDir "D:\SteamLibrary\steamapps\common\Hearts of Iron IV"'
    }
    $ExePath = Join-Path $GameDir 'hoi4.exe'
} elseif (-not $GameDir) {
    $GameDir = Split-Path -Parent $ExePath
}
$ExePath = (Resolve-Path $ExePath).Path
$Backup  = $ExePath + $BackupSuffix

Write-Host "Achievements Enabler $ToolVersion"
Write-Step "Hearts of Iron IV: $GameDir"
$bytes = [IO.File]::ReadAllBytes($ExePath)
$state = Get-PatchState $bytes
foreach ($i in $state.Items) { Write-Host ("    [{0,-8}] {1}" -f $i.State, $i.Patch.Name) }

if ($Check) {
    Write-Host ''
    Write-Host "hoi4.exe: $($state.Overall)"
    Write-Host ("Backup:   {0}" -f $(if (Test-Path $Backup) { $Backup } else { 'none' }))
    $modFile = Join-Path (Join-Path (Get-UserDir) 'mod') "$ModFolder.mod"
    Write-Host ("Mod:      {0}" -f $(if (Test-Path $modFile) { 'installed' } else { 'not installed' }))
    return
}

if ($Restore) {
    Assert-GameClosed
    Write-Step 'Restoring the original hoi4.exe'
    if ($state.Overall -eq 'original') {
        Write-Ok 'hoi4.exe is already unpatched.'
    } elseif (-not (Test-Path $Backup)) {
        Write-Note "No backup found. Restore it with Steam instead: right-click Hearts of Iron IV > Properties > Installed Files > Verify integrity of game files."
    } else {
        # Only restore if the backup is exactly this exe before patching.
        $orig = [IO.File]::ReadAllBytes($Backup)
        $origState = Get-PatchState $orig
        $match = $false
        if ($origState.Overall -eq 'original' -and $orig.Length -eq $bytes.Length) {
            foreach ($i in $origState.Items) { [AaBytes]::Write($orig, $i.Offset, $i.Patch.Patched) }
            $match = [Linq.Enumerable]::SequenceEqual([byte[]]$orig, [byte[]]$bytes)
        }
        if ($match) {
            Copy-Item -Force $Backup $ExePath
            Remove-Item -Force $Backup
            Write-Ok 'Original hoi4.exe restored.'
        } else {
            Write-Note 'The backup is from a different game version. Use Steam > Verify integrity of game files instead.'
        }
    }
    if (-not $SkipMod) {
        Write-Step 'Removing the mod'
        Remove-Mod
    }
    return
}

# Install
switch ($state.Overall) {
    'patched' {
        Write-Ok 'hoi4.exe is already patched.'
    }
    'original' {
        Assert-GameClosed
        Write-Step 'Backing up and patching hoi4.exe'
        Copy-Item -Force $ExePath $Backup
        Write-Ok "Backup: $Backup"
        foreach ($i in $state.Items) { [AaBytes]::Write($bytes, $i.Offset, $i.Patch.Patched) }
        $verify = Get-PatchState $bytes
        if ($verify.Overall -ne 'patched') { throw 'Patch self-check failed; hoi4.exe was not changed.' }
        $tmp = $ExePath + '.achievements_tmp'
        try {
            [IO.File]::WriteAllBytes($tmp, $bytes)
            Move-Item -Force $tmp $ExePath
        } catch [UnauthorizedAccessException] {
            if (Test-Path $tmp) { Remove-Item -Force $tmp }
            throw 'No permission to write hoi4.exe. Run this again as administrator.'
        }
        Write-Ok 'hoi4.exe patched.'
    }
    default {
        $why = ($state.Items | ForEach-Object { "$($_.Patch.Name): original x$($_.OrigHits), patched x$($_.DoneHits)" }) -join '; '
        throw "This hoi4.exe doesn't match the known code, so it was left alone (a game update probably changed it). Details: $why"
    }
}

if (-not $SkipMod) {
    Write-Step "Installing the '$ModName' mod"
    Install-Mod $GameDir
}

Write-Host ''
Write-Host 'Done. Last step: in the Paradox launcher, add "Achievements Enabler" to your playset (Playsets > Add mods).' -ForegroundColor Green
Write-Host 'Run this script again after every HoI4 update.' -ForegroundColor Green
