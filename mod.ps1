#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidateSet('Install','Status','Remove','Verify')]
    [string] $Action = 'Status',
    [string] $GameDir
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Steam Windows build 27559172. Offsets and PO entry IDs belong to this exact build.
$exeHash = '067E46AAA00F85EE08BD354896548DB189501E7AB9F3D22F6524EC0B1C3A4CAD'
$baseHash = '62AA75BCF60A1AA260CB7FC0360A5A2C7C7A65AE96C52E7F3C6B3CD5C8BF5DEB'
$cfgHash = '0C5F55402CDC7DBD8EA57CD9114933A401A86986FA76962B2094CB51B65C0017'
$poHash = '15AFC2D3393E0D7A18A4E3EC3E4087C20897C512B955DEA0B0614D5EC29FBB52'
$utf8 = [Text.UTF8Encoding]::new($false, $true)

function Get-BytesDigest([byte[]]$Bytes) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-','') }
    finally { $sha.Dispose() }
}

function Test-ModFile([string]$Path, [string]$Digest) {
    return (Test-Path -LiteralPath $Path -PathType Leaf) -and
        ((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -eq $Digest)
}

function Find-GameFolder {
    $steam = (Get-ItemPropertyValue -LiteralPath 'HKCU:\Software\Valve\Steam' -Name SteamPath -ErrorAction SilentlyContinue)
    if ($steam) {
        $libraries = @($steam)
        $index = Join-Path $steam 'steamapps\libraryfolders.vdf'
        if (Test-Path -LiteralPath $index) {
            foreach ($line in [IO.File]::ReadLines($index)) {
                if ($line -match '^\s*"path"\s+"([^"]+)"') {
                    $libraries += $Matches[1].Replace('\\','\')
                }
            }
        }
        foreach ($folder in $libraries) {
            $candidate = Join-Path $folder 'steamapps\common\Melvor Idle 2'
            if (Test-Path -LiteralPath (Join-Path $candidate 'Melvor2.exe') -PathType Leaf) {
                return $candidate
            }
        }
    }
    throw '找不到游戏。请把包含 Melvor2.exe 的文件夹拖到对应的 .cmd 文件上。'
}

function New-TranslationBytes([string]$Exe) {
    # Only read the embedded zh_CN.po. Never load or execute the game.
    $file = [IO.File]::OpenRead($Exe)
    try {
        $file.Position = 641743904
        $reader = [IO.BinaryReader]::new($file)
        $data = $reader.ReadBytes(2490501)
    } finally { $file.Dispose() }
    if ((Get-BytesDigest $data) -ne $baseHash) { throw '原版简中词库校验失败。' }
    $blocks = $utf8.GetString($data).TrimEnd("`n").Split(
        [string[]]@("`n`n"), [StringSplitOptions]::None)
    if ($blocks.Count -ne 11994 -or !$blocks[11917].StartsWith('#~ ')) {
        throw '原版词库结构异常。'
    }
    # The PO header occupies index 0. Obsolete entries start at index 11917.
    $blocks = $blocks[0..11916]
    $seen = @{}
    $lines = [IO.File]::ReadAllLines((Join-Path $PSScriptRoot 'translations.tsv'), $utf8)
    foreach ($line in $lines) {
        if ($line -notmatch '^([1-9][0-9]*)\t([^\t]+)$') { throw '修订表格式错误。' }
        $id = [int]$Matches[1]
        $value = $Matches[2]
        if ($id -gt 11916 -or $seen.ContainsKey($id)) { throw "词条编号超出范围或重复 $id" }
        $seen[$id] = $true
        $entry = $blocks[$id]
        $mark = [regex]::Match($entry, '(?m)^msgstr(?:\[0\])? ')
        if (!$mark.Success) { throw "找不到译文位置 $id" }
        $entry = $entry.Substring(0, $mark.Index + $mark.Length) + '"' + $value + '"'
        if ($id -in @(9256, 9258, 10133)) {
            # Godot handles a literal backslash followed by n differently from a newline.
            # Supply both lookup keys without including any English source strings here.
            $key = [regex]::Match($entry, '(?s)\nmsgid "(.*?)"\nmsgstr ').Groups[1].Value
            $key = $key.Replace('"' + "`n" + '"', '').Replace('\\n','\n')
            $entry = $entry.Replace('\\n', '\\"' + "`n" + '"n')
            $alias = 'msgid "' + $key + '"' + "`n" + 'msgstr "' + $value + '"'
            $entry = $alias + "`n`n" + $entry
        }
        $blocks[$id] = $entry
    }
    if ($seen.Count -ne 2180) { throw '修订条目数不符。' }
    $output = $utf8.GetBytes(($blocks -join "`n`n") + "`n")
    if ((Get-BytesDigest $output) -ne $poHash) { throw '生成的词库校验失败，未安装。' }
    return ,$output
}

function Write-NewModFile([string]$Path, [byte[]]$Bytes, [string]$Digest) {
    $temp = $Path + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
    try {
        [IO.File]::WriteAllBytes($temp, $Bytes)
        if (!(Test-ModFile $temp $Digest)) { throw '写入校验失败。' }
        [IO.File]::Move($temp, $Path)
    } finally {
        if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
    }
}

if (!$GameDir) { $GameDir = Find-GameFolder }
$GameDir = (Resolve-Path -LiteralPath $GameDir).ProviderPath
$exe = Join-Path $GameDir 'Melvor2.exe'
if (!(Test-Path -LiteralPath $exe -PathType Leaf)) { throw '所选目录下找不到 Melvor2.exe。' }
$cfg = Join-Path $GameDir 'override.cfg'
$mod = Join-Path $GameDir 'melvor_zh_polish'
$po = Join-Path $mod 'zh_CN.po'
if ($PSScriptRoot -eq $GameDir -or $PSScriptRoot -eq $mod) {
    throw '请先把整个 Mod 压缩包解压到游戏目录以外的位置。'
}
foreach ($path in @($mod,$cfg,$po)) {
    if ((Test-Path -LiteralPath $path) -and
        ((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "检测到链接，已停止操作 $path"
    }
}
$hasCfg = Test-ModFile $cfg $cfgHash
$hasPo = Test-ModFile $po $poHash
Write-Output "游戏目录 $GameDir"
if ($Action -eq 'Status') {
    $ok = Test-ModFile $exe $exeHash
    Write-Output "游戏版本匹配 $ok    配置匹配 $hasCfg    词库匹配 $hasPo"
    if ($ok -and $hasCfg -and $hasPo) { Write-Output '简中润色 Mod 2.0 已安装。' }
    elseif (!$ok) { Write-Output '游戏版本不匹配，建议先停用本版 Mod。' }
    else { Write-Output '尚未安装，或存在其他配置。' }
    return
}
if ($Action -ne 'Verify') {
    if (Get-Process -Name Melvor2 -ErrorAction SilentlyContinue | Where-Object { !$_.Path -or $_.Path -eq $exe }) { throw '请先退出梅尔沃放置 2。' }
    if (((Test-Path -LiteralPath $cfg) -and !$hasCfg) -or
        ((Test-Path -LiteralPath $po) -and !$hasPo)) {
        throw '检测到其他配置、不同版本或手动修改的文件。为避免覆盖，请先核对现有文件。'
    }
}
if ($Action -eq 'Remove') {
    # Removal must work even after Steam replaces the executable.
    if ($hasCfg) { Remove-Item -LiteralPath $cfg }
    if ($hasPo) { Remove-Item -LiteralPath $po }
    if ($hasPo -and !(Get-ChildItem -LiteralPath $mod -Force)) { [IO.Directory]::Delete($mod, $false) }
    Write-Output '本版 Mod 已停用。'
    return
}
if (!(Test-ModFile $exe $exeHash)) { throw '版本不匹配。本版仅支持 Steam Windows 构建 27559172。' }
$source = Join-Path $PSScriptRoot 'loader.cfg'
if (!(Test-ModFile $source $cfgHash)) { throw '安装包内配置校验失败。' }
$translation = New-TranslationBytes $exe
if ($Action -eq 'Verify') {
    Write-Output "已验证 2180 条修订，未写入文件。SHA256 $poHash"
    return
}
if (!$hasPo) {
    [void][IO.Directory]::CreateDirectory($mod)
    Write-NewModFile $po $translation $poHash
}
if (!$hasCfg) { Write-NewModFile $cfg ([IO.File]::ReadAllBytes($source)) $cfgHash }
Write-Output '简中润色 Mod 2.0 已安装。请在 Steam 中启动游戏，选择简体中文。'
