[CmdletBinding()]
param(
    [string]$RepoRoot,
    [switch]$PrintStyleCounts
)

# GYM-52: design/tokens.json is the source of truth for design values.
# 1. GymTheme.swift mirrors every token (colors, spacing, radius, size, opacity).
# 2. The AccentColor asset equals accent-foreground.
# 3. Declared contrast pairs meet their minimum in every theme.
# 4. Style literals in App/ and Features/ never grow (ratchet against design/style-lint-baseline.json).

$ErrorActionPreference = 'Stop'
if (-not $RepoRoot) { $RepoRoot = Join-Path $PSScriptRoot '..' }
$RepoRoot = (Resolve-Path $RepoRoot).Path

$tokensPath = Join-Path $RepoRoot 'design/tokens.json'
$themePath = Join-Path $RepoRoot 'GymChecklist/Core/UI/GymTheme.swift'
$accentPath = Join-Path $RepoRoot 'GymChecklist/Assets.xcassets/AccentColor.colorset/Contents.json'
$baselinePath = Join-Path $RepoRoot 'design/style-lint-baseline.json'
$projectPath = Join-Path $RepoRoot 'GymChecklist.xcodeproj/project.pbxproj'

$failures = New-Object System.Collections.Generic.List[string]
function Add-Failure([string]$message) { $script:failures.Add($message) }

function ConvertTo-Camel([string]$name) {
    $parts = $name -split '-'
    $result = $parts[0]
    for ($i = 1; $i -lt $parts.Count; $i++) {
        $result += $parts[$i].Substring(0, 1).ToUpperInvariant() + $parts[$i].Substring(1)
    }
    return $result
}

function ConvertFrom-CssColor([string]$value) {
    $v = $value.Trim().ToLowerInvariant()
    if ($v -match '^#([0-9a-f]{6})$') {
        return [pscustomobject]@{
            R = [Convert]::ToInt32($v.Substring(1, 2), 16)
            G = [Convert]::ToInt32($v.Substring(3, 2), 16)
            B = [Convert]::ToInt32($v.Substring(5, 2), 16)
            A = 1.0
        }
    }
    if ($v -match '^rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*(?:,\s*([0-9.]+)\s*)?\)$') {
        $alpha = 1.0
        if ($Matches[4]) { $alpha = [double]::Parse($Matches[4], [Globalization.CultureInfo]::InvariantCulture) }
        return [pscustomobject]@{ R = [int]$Matches[1]; G = [int]$Matches[2]; B = [int]$Matches[3]; A = $alpha }
    }
    throw "Unsupported color value in tokens.json: $value"
}

function ConvertFrom-SwiftRgb([string]$arguments) {
    if ($arguments -notmatch '^\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*(?:,\s*alpha:\s*([0-9.]+)\s*)?$') {
        throw "Unsupported rgb(...) arguments in GymTheme.swift: $arguments"
    }
    $alpha = 1.0
    if ($Matches[4]) { $alpha = [double]::Parse($Matches[4], [Globalization.CultureInfo]::InvariantCulture) }
    return [pscustomobject]@{ R = [int]$Matches[1]; G = [int]$Matches[2]; B = [int]$Matches[3]; A = $alpha }
}

function Test-SameColor($a, $b) {
    return ($a.R -eq $b.R -and $a.G -eq $b.G -and $a.B -eq $b.B -and [math]::Abs($a.A - $b.A) -lt 0.0001)
}

function Format-Color($c) { return ('rgb({0}, {1}, {2}, a={3})' -f $c.R, $c.G, $c.B, $c.A) }

$tokens = Get-Content -Raw $tokensPath | ConvertFrom-Json
$theme = Get-Content -Raw $themePath
$themeIds = @($tokens.color.themes | ForEach-Object { $_.id })
if ($themeIds.Count -ne 2 -or $themeIds[0] -ne 'light' -or $themeIds[1] -ne 'dark') {
    Add-Failure 'tokens.json color.themes must be exactly [light, dark] in that order.'
}

# --- Parse GymTheme.swift -------------------------------------------------
$swiftColors = @{}
foreach ($m in [regex]::Matches($theme, '(?m)^\s*static let (\w+) = semanticColor\(light: rgb\(([^)]*)\), dark: rgb\(([^)]*)\)\)\s*$')) {
    $swiftColors[$m.Groups[1].Value] = [pscustomobject]@{
        Kind = 'value'
        light = ConvertFrom-SwiftRgb $m.Groups[2].Value
        dark = ConvertFrom-SwiftRgb $m.Groups[3].Value
    }
}
foreach ($m in [regex]::Matches($theme, '(?m)^\s*static let (\w+) = ([a-z]\w*)\s*$')) {
    $swiftColors[$m.Groups[1].Value] = [pscustomobject]@{ Kind = 'alias'; Target = $m.Groups[2].Value }
}
if ($theme -match 'semanticColor\(light: \.|dark: \.(black|white)') {
    Add-Failure 'GymTheme.swift must spell colors as rgb(...) so they can be checked against tokens.json.'
}

$swiftNumberExpressions = @{}
foreach ($m in [regex]::Matches($theme, '(?m)^\s*static let (\w+): (?:CGFloat|Double) = ([\w.]+)\s*$')) {
    $swiftNumberExpressions[$m.Groups[1].Value] = $m.Groups[2].Value
}
function Resolve-SwiftNumber([string]$name, [int]$depth = 0) {
    if ($depth -gt 8) { throw "Swift number alias cycle at $name" }
    $expr = $script:swiftNumberExpressions[$name]
    if ($null -eq $expr) { return $null }
    $parsed = 0.0
    if ([double]::TryParse($expr, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$parsed)) { return $parsed }
    return Resolve-SwiftNumber $expr ($depth + 1)
}

# --- Colors ----------------------------------------------------------------
$colorByName = @{}
foreach ($token in $tokens.color.tokens) { $colorByName[$token.name] = $token }

function Resolve-TokenColor([string]$name, [string]$themeId, [int]$depth = 0) {
    if ($depth -gt 8) { throw "Color alias cycle at $name" }
    $token = $script:colorByName[$name]
    if ($null -eq $token) { throw "Unknown color token: $name" }
    $value = $token.value
    if ($value -is [string]) {
        if ($value -match '^\{([A-Za-z0-9_.-]+)\}$') { return Resolve-TokenColor $Matches[1] $themeId ($depth + 1) }
        return ConvertFrom-CssColor $value
    }
    $themed = $value.$themeId
    if ($themed -match '^\{([A-Za-z0-9_.-]+)\}$') { return Resolve-TokenColor $Matches[1] $themeId ($depth + 1) }
    return ConvertFrom-CssColor $themed
}

$documentedSwift = @{}
foreach ($token in $tokens.color.tokens) {
    if ($token.scope -eq 'brand') { continue }
    $swiftName = ConvertTo-Camel $token.name
    $documentedSwift[$swiftName] = $true
    $swift = $swiftColors[$swiftName]
    if ($null -eq $swift) { Add-Failure "GymTheme.$swiftName is missing (color token '$($token.name)')."; continue }

    if ($token.value -is [string] -and $token.value -match '^\{([A-Za-z0-9_.-]+)\}$') {
        $expected = ConvertTo-Camel $Matches[1]
        if ($swift.Kind -ne 'alias' -or $swift.Target -ne $expected) {
            Add-Failure "GymTheme.$swiftName must alias GymTheme.$expected (tokens.json '$($token.name)')."
        }
        continue
    }
    if ($swift.Kind -ne 'value') { Add-Failure "GymTheme.$swiftName is an alias but '$($token.name)' has its own values."; continue }
    foreach ($themeId in 'light', 'dark') {
        $expected = Resolve-TokenColor $token.name $themeId
        if (-not (Test-SameColor $expected $swift.$themeId)) {
            Add-Failure "GymTheme.$swiftName $themeId is $(Format-Color $swift.$themeId); tokens.json '$($token.name)' says $(Format-Color $expected)."
        }
    }
}
foreach ($name in $swiftColors.Keys) {
    if (-not $documentedSwift.ContainsKey($name)) { Add-Failure "GymTheme.$name has no token in design/tokens.json." }
}

# --- Numbers -------------------------------------------------------------
$documentedNumbers = @{}
foreach ($family in 'spacing', 'radius', 'size', 'opacity') {
    foreach ($token in $tokens.$family.tokens) {
        $swiftName = ConvertTo-Camel $token.name
        $documentedNumbers[$swiftName] = $true
        $expected = [double]::Parse(($token.value -replace 'px$', ''), [Globalization.CultureInfo]::InvariantCulture)
        $actual = Resolve-SwiftNumber $swiftName
        if ($null -eq $actual) { Add-Failure "GymTheme.$swiftName is missing ($family token '$($token.name)')."; continue }
        if ([math]::Abs($actual - $expected) -gt 0.0001) {
            Add-Failure "GymTheme.$swiftName is $actual; tokens.json '$($token.name)' says $expected."
        }
    }
}
foreach ($name in $swiftNumberExpressions.Keys) {
    if (-not $documentedNumbers.ContainsKey($name)) { Add-Failure "GymTheme.$name has no token in design/tokens.json." }
}

# --- AccentColor asset ---------------------------------------------------
if (-not (Test-Path $accentPath)) {
    Add-Failure 'Assets.xcassets/AccentColor.colorset is missing.'
} else {
    $accent = Get-Content -Raw $accentPath | ConvertFrom-Json
    foreach ($entry in $accent.colors) {
        $themeId = 'light'
        if ($entry.appearances | Where-Object { $_.value -eq 'dark' }) { $themeId = 'dark' }
        $c = $entry.color.components
        $actual = [pscustomobject]@{ R = [Convert]::ToInt32($c.red, 16); G = [Convert]::ToInt32($c.green, 16); B = [Convert]::ToInt32($c.blue, 16); A = 1.0 }
        $expected = Resolve-TokenColor 'accent-foreground' $themeId
        if (-not (Test-SameColor $expected $actual)) { Add-Failure "AccentColor $themeId must equal accent-foreground ($(Format-Color $expected))." }
    }
}
$project = Get-Content -Raw $projectPath
if (([regex]::Matches($project, 'ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor;')).Count -lt 2) {
    Add-Failure 'Debug and Release must set ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor.'
}

# --- Contrast ------------------------------------------------------------
function Get-Luminance($c) {
    $channels = foreach ($v in $c.R, $c.G, $c.B) {
        $s = $v / 255.0
        if ($s -le 0.03928) { $s / 12.92 } else { [math]::Pow(($s + 0.055) / 1.055, 2.4) }
    }
    return 0.2126 * $channels[0] + 0.7152 * $channels[1] + 0.0722 * $channels[2]
}
foreach ($check in $tokens.contrast) {
    foreach ($themeId in 'light', 'dark') {
        $fg = Resolve-TokenColor $check.fg $themeId
        $bg = Resolve-TokenColor $check.bg $themeId
        if ($fg.A -lt 1 -or $bg.A -lt 1) { Add-Failure "Contrast pair $($check.fg)/$($check.bg) uses a translucent color."; continue }
        $l1 = Get-Luminance $fg; $l2 = Get-Luminance $bg
        $ratio = ([math]::Max($l1, $l2) + 0.05) / ([math]::Min($l1, $l2) + 0.05)
        if ($ratio -lt [double]$check.min) {
            Add-Failure ('Contrast {0} on {1} ({2}) is {3:N2}:1, below {4}:1.' -f $check.fg, $check.bg, $themeId, $ratio, $check.min)
        }
    }
}

# --- Style-literal ratchet -------------------------------------------------
$stylePatterns = @(
    'cornerRadius:\s*\d',
    'Color\.(primary|secondary|white|black|gray|red|green|blue|orange|yellow|purple|pink)\b',
    '(\(|:\s)\.(orange|red|green|blue|gray|yellow|purple|pink|white|black)\b',
    '(foregroundStyle|foregroundColor|tint)\(\.(primary|secondary|tertiary)\)',
    '\.font\(\.system\(size:',
    '\.opacity\(0?\.\d+\)',
    '\b(spacing|minHeight|height|width|minimum|lineWidth):\s*[1-9]\d*(\.\d+)?\b',
    'GymTheme\.\w+\s*[+\-*]\s*\d'
)
$baseline = @{}
if (Test-Path $baselinePath) {
    $raw = Get-Content -Raw $baselinePath | ConvertFrom-Json
    foreach ($p in $raw.files.PSObject.Properties) { $baseline[$p.Name] = [int]$p.Value.count }
}
$sources = Get-ChildItem -Recurse -File -Filter '*.swift' -Path (Join-Path $RepoRoot 'GymChecklist/App'), (Join-Path $RepoRoot 'GymChecklist/Features')
$counts = @{}
foreach ($file in $sources) {
    $relative = $file.FullName.Substring($RepoRoot.Length).TrimStart('\', '/') -replace '\\', '/'
    $count = 0
    foreach ($line in Get-Content $file.FullName) {
        if ($line -match 'signInWithAppleButtonStyle' -or $line -match '^\s*//') { continue }
        foreach ($pattern in $stylePatterns) { if ($line -match $pattern) { $count++; break } }
    }
    $counts[$relative] = $count
    $allowed = 0
    if ($baseline.ContainsKey($relative)) { $allowed = $baseline[$relative] }
    if ($count -gt $allowed) {
        Add-Failure "$relative has $count style-literal lines (baseline $allowed). Use GymTheme tokens instead of literals."
    } elseif ($count -lt $allowed) {
        Add-Failure "$relative now has $count style-literal lines; lower its baseline from $allowed in design/style-lint-baseline.json."
    }
}
foreach ($name in $baseline.Keys) {
    if (-not $counts.ContainsKey($name)) { Add-Failure "design/style-lint-baseline.json lists $name, which no longer exists." }
}
if ($PrintStyleCounts) { $counts.GetEnumerator() | Sort-Object Name | ForEach-Object { '{0} {1}' -f $_.Value, $_.Name } }

if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Host "FAIL: $_" }
    throw "Design token contract failed with $($failures.Count) issue(s)."
}
Write-Host ('Design token contract: PASS ({0} colors, {1} numbers, {2} contrast checks, {3} files linted)' -f $swiftColors.Count, $swiftNumberExpressions.Count, @($tokens.contrast).Count, $counts.Count)
