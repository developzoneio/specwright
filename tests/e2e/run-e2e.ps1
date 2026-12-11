#requires -Version 7.0
<#
.SYNOPSIS
    specwright: headless behavioral eval harness for commands and gates (SW-27).

.DESCRIPTION
    Drives real `claude -p` (headless) sessions against a throwaway copy of a
    fixture project, one scenario per run, and asserts on PRODUCED ARTIFACTS
    (files, frontmatter, status values) rather than transcript wording.

    Isolation: each scenario gets a fresh "fake home" directory with the
    engine installed into it via install.ps1 -BasePath <fakehome>/.claude
    (the same sandbox pattern CI's install/uninstall round-trip job uses),
    and a fresh workspace directory holding the project under test. The
    claude subprocess runs with HOME/USERPROFILE pointed at the fake home and
    cwd set to the workspace, so `~/.claude/...` (used literally in command
    prompts, e.g. setup.md Phase 0) and `${HOME}` (used in settings.json hook
    command strings) both resolve to the sandbox, never the real user
    install. --setting-sources project is passed as a second, independent
    guarantee that no real user-scope settings.json can merge in.

    Neither of those stops the ANCESTOR WALK (SW-73): when no git root stops
    it, Claude Code loads every ancestor `.claude/` of the cwd as PROJECT
    scope, which outranks the fake home's user scope. So the sandbox root
    must have no `.claude/` above it. On Windows GetTempPath() sits under the
    user profile (next to the real ~/.claude), so the root defaults to
    <SystemDrive>\sd-e2e there; Unix keeps GetTempPath(). SD_E2E_ROOT
    overrides both.

    Debug switches (any non-empty value turns one on): SD_E2E_DEBUG prints
    claude's result and the workspace's events.jsonl; SD_E2E_KEEP keeps the
    workspace and fake home; SD_E2E_TRANSCRIPT (SW-79) drops
    --no-session-persistence so the session transcript is written under
    <fakeHome>/.claude/projects/, and implies SD_E2E_KEEP.

    -ResultsFile <path> (SW-77) also writes the run as JSON: date, mode,
    claude version, auth mode, OS, git commit, and per scenario the result,
    assertion counts, exit code, total_cost_usd and duration. It holds no
    prompt, transcript or credential. Nothing is written on the exit-2
    prerequisite path, since no scenario ran.

    Each scenario directory under scenarios/<name>/ may contain:
      source.txt   - optional, one line: a repo-relative path to copy as the
                      base workspace (e.g. examples/fixture-project).
      workspace/   - optional overlay copied on top of the base afterward
                      (added/overwritten files only - mirrors the
                      tests/contract-lint fixture _base + overlay pattern).
      prompt.txt   - the literal prompt fed to `claude -p`.
      expect.json  - declarative assertions evaluated after the run.
      budget.txt   - optional, one line: --max-budget-usd override (default 3).
      timeout.txt  - optional, one line: seconds before claude -p is killed
                      (default 600). An explicit -TimeoutSeconds wins over it.
      requires.txt - optional, one command name per line that must be on
                      PATH (e.g. node, npm); checked by the preflight.
      replies.txt  - optional (SW-103), one reply per line. After prompt.txt,
                      each reply is sent as its own turn with --resume on the
                      same session, so each gate ends a turn as it does with a
                      person. budget.txt and timeout.txt apply per turn;
                      duration covers every turn, cost is the last turn's
                      (the CLI reports a resumed session's cumulative cost),
                      permission_denials are merged, and any turn that could
                      not run makes the scenario "could not run".

    Preflight: before any sandbox is built, the harness checks the claude
    CLI (present, >= the minimum version), that some claude auth is
    available (CLAUDE_CODE_OAUTH_TOKEN or ANTHROPIC_API_KEY - subscription
    auth needs no API key), and every requires.txt command of the selected
    scenarios, and that no ancestor of the sandbox root holds a `.claude/`
    (SW-73). A missing prerequisite exits 2 with the dependency named, never
    as a failed assertion.

    Credentials file (SW-106): ~/.claude/.credentials.json is never copied
    into a fake home unless -CopyCredentials is passed. A copy forks a
    single-use OAuth refresh token, so a sandbox run that refreshes it can
    log out the real CLI (it did during SW-68). With the switch, the file is
    copied in addition to any auth variable, and removed again from a fake
    home that SD_E2E_KEEP or SD_E2E_TRANSCRIPT keeps. The authMode in
    -ResultsFile names what the child claude was actually handed.

    Assertion type transcript-contains-section (SW-99) is the one assertion
    that reads the session transcript. It compares ARTIFACT text - the shown
    lines of each gate-briefs.md section the run wrote - with the main
    thread's assistant text, verbatim, so it asserts no model phrasing. A
    scenario that uses it keeps its session (no --no-session-persistence)
    whatever SD_E2E_TRANSCRIPT says, and a missing transcript fails it.

    Assertion type transcript-not-matches (SW-113) reads the same main-thread
    text blocks: a regex must match none of them in any turn. Tool calls, tool
    results and subagent transcripts are not read. No transcript, or zero text
    blocks, fails; -SelfTest checks both offline.

    -SelfTest first checks the auth plan offline (SW-106): an auth variable
    means no copy, no variable and no switch means exit 2, the switch means a
    copy. It needs no claude CLI and no auth, and a failure stops the
    self-test before any paid run. It then re-runs the negative scenarios (03, 04) once per guard
    mutation of spec-gate's installed hook files - an always-allow stub, and
    the real hook with its deny JSON in the pre-SW-80 shape (SW-82) - and
    asserts they now FAIL, proving the harness would catch a regression that
    removes the guard or breaks its output (mirrors
    tests/hooks/run-conformance.ps1 and tests/contract-lint/run-selftest.ps1's
    own -SelfTest modes). Before those paid runs it checks
    transcript-contains-section offline against built transcripts (SW-99):
    a printed brief must pass, and a brief that was only written, only
    printed by a subagent, paraphrased, or has no transcript must fail.
    Multi-turn cases (SW-103) prove every turn's session is read.

    A scenario whose claude -p timed out, printed no parseable result, or
    returned is_error: true "could not run" (SW-81): its assertions are
    skipped, it is reported as [ERROR] and counted apart from failed
    assertions, and the run exits 1. Under -SelfTest it fails the self-test,
    since a session that never ran cannot show the guard was exercised.

.NOTES
    PURE ASCII ONLY (see hooks/powershell/prompt-router.ps1 for why).
    Single cross-platform runner by design, same posture as
    tests/hooks/run-conformance.ps1 and tests/contract-lint/run-selftest.ps1:
    this is a test harness, not a hooks/ file, so the "hooks ship in pairs"
    rule in CLAUDE.md does not apply.
#>

[CmdletBinding()]
param(
    [string]$Case,
    [switch]$SelfTest,
    [switch]$CopyCredentials,
    [int]$TimeoutSeconds = 600,
    [string]$ResultsFile
)

$ErrorActionPreference = 'Stop'
$script:timeoutExplicit = $PSBoundParameters.ContainsKey('TimeoutSeconds')

$scriptDir    = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot     = (Resolve-Path (Join-Path $scriptDir '..' '..')).Path
$scenariosDir = Join-Path $scriptDir 'scenarios'
$installPs1   = Join-Path $repoRoot 'install' 'install.ps1'

$script:pass = 0
$script:fail = 0
$script:couldNotRun = 0
$script:claudeVersion = $null
$script:authMode = $null
$script:authPlan = $null
$script:scenarioResults = [System.Collections.Generic.List[object]]::new()

function Write-Ok   { param([string]$m) Write-Host "  [OK]   $m"; $script:pass++ }
function Write-Bad  { param([string]$m) Write-Host "  [FAIL] $m"; $script:fail++ }
function Write-Info { param([string]$m) Write-Host "         $m" }
function Write-CouldNotRun { param([string]$m) Write-Host "  [ERROR] $m"; $script:couldNotRun++ }

# ---- prerequisites -----------------------------------------------------------

$script:minClaudeVersion = [version]'2.1.196'

function Exit-MissingPrereq {
    # A missing prerequisite exits 2 and names the dependency, before any
    # sandbox is built - it must never surface as a failed scenario assertion.
    param([string]$Message)
    Write-Host "[FAIL] $Message"
    Write-Host '       See tests/e2e/README.md "Prerequisites".'
    exit 2
}

function Test-EnvSet {
    # GitHub Actions sets an env var bound to an absent secret to "", so an
    # empty value counts as unset.
    param([string]$Name)
    return (-not [string]::IsNullOrWhiteSpace([Environment]::GetEnvironmentVariable($Name)))
}

function Get-CredentialsPath {
    return (Join-Path $HOME '.claude' '.credentials.json')
}

function Get-AuthPlan {
    # SW-106: what the child claude will be handed. Reads only whether the
    # variables are set and whether the credentials file exists - never a
    # value, never the file's content. Problem is $null, 'no-auth' or
    # 'file-missing'. Label names the credentials the child receives, so with
    # both variables set it says the key wins (claude -p prefers it), and it
    # never claims a file it did not copy.
    param([bool]$CopyRequested, [string]$FilePath)
    $hasOAuth = Test-EnvSet 'CLAUDE_CODE_OAUTH_TOKEN'
    $hasKey = Test-EnvSet 'ANTHROPIC_API_KEY'
    $fileExists = Test-Path -LiteralPath $FilePath
    $copyFile = $CopyRequested -and $fileExists

    $label = $null
    if ($hasKey -and $hasOAuth) {
        $label = 'API key (ANTHROPIC_API_KEY; CLAUDE_CODE_OAUTH_TOKEN also passed, claude prefers the key)'
    } elseif ($hasKey) {
        $label = 'API key (ANTHROPIC_API_KEY)'
    } elseif ($hasOAuth) {
        $label = 'subscription (CLAUDE_CODE_OAUTH_TOKEN)'
    }
    if ($copyFile) {
        $suffix = 'copied ~/.claude/.credentials.json (content not inspected)'
        $label = $(if ($label) { "$label + $suffix" } else { $suffix })
    }

    $problem = $null
    if (-not $label) {
        $problem = $(if ($CopyRequested) { 'file-missing' } else { 'no-auth' })
    }
    return [pscustomobject]@{
        Label            = $label
        CopyFile         = $copyFile
        Problem          = $problem
        KeyShadowsOthers = ($hasKey -and ($hasOAuth -or $copyFile))
        CopyIgnored      = ($CopyRequested -and -not $fileExists -and $null -eq $problem)
    }
}

function Get-NoAuthMessage {
    param($Plan)
    if ($Plan.Problem -eq 'file-missing') {
        return ('-CopyCredentials was passed but ~/.claude/.credentials.json was not found, and no auth variable is set. ' +
            'Set CLAUDE_CODE_OAUTH_TOKEN (subscription - run `claude setup-token`) or ANTHROPIC_API_KEY (API billing).')
    }
    return ('no claude auth found. Set CLAUDE_CODE_OAUTH_TOKEN (subscription - run `claude setup-token`) ' +
        'or ANTHROPIC_API_KEY (API billing). run-e2e.ps1 no longer copies ~/.claude/.credentials.json by default, ' +
        'because that can rotate the refresh token and log out your real CLI (SW-68). ' +
        'Pass -CopyCredentials to opt in.')
}

function Get-ScenarioRequirements {
    # Optional requires.txt: one command name per line that must be on PATH
    # for this scenario (blank lines and # comments ignored).
    param([string]$ScenarioDir)
    $p = Join-Path $ScenarioDir 'requires.txt'
    if (-not (Test-Path -LiteralPath $p)) { return @() }
    return @(Get-Content -LiteralPath $p |
        ForEach-Object { $_.Trim() } |
        Where-Object { $_ -and -not $_.StartsWith('#') })
}

function Assert-Prerequisites {
    param([string[]]$ScenarioDirs)

    if ($null -eq (Get-Command claude -ErrorAction SilentlyContinue)) {
        Exit-MissingPrereq 'claude CLI not found on PATH; the e2e harness drives real `claude -p` sessions.'
    }
    $versionText = (& claude --version 2>$null | Out-String).Trim()
    if ($versionText -notmatch '(\d+\.\d+\.\d+)') {
        Exit-MissingPrereq "claude CLI version unreadable ('claude --version' printed '$versionText'); need $($script:minClaudeVersion) or later."
    }
    $script:claudeVersion = [version]$Matches[1]
    if ($script:claudeVersion -lt $script:minClaudeVersion) {
        Exit-MissingPrereq "claude CLI $($script:claudeVersion) is older than the required $($script:minClaudeVersion); update the claude CLI."
    }
    Write-Host "[INFO] claude CLI: $($script:claudeVersion)"

    $plan = Get-AuthPlan -CopyRequested $CopyCredentials.IsPresent -FilePath (Get-CredentialsPath)
    $script:authPlan = $plan
    $script:authMode = $plan.Label
    if ($plan.Problem) {
        Exit-MissingPrereq (Get-NoAuthMessage -Plan $plan)
    }
    Write-Host "[INFO] auth: $($plan.Label)"
    if ($plan.CopyIgnored) {
        Write-Host '[WARN] -CopyCredentials was passed but ~/.claude/.credentials.json was not found; nothing is copied.'
    }
    if ($plan.KeyShadowsOthers) {
        Write-Host '[WARN] ANTHROPIC_API_KEY is also set; claude -p prefers it, so this run bills the API, not the subscription. Unset it to run on the subscription.'
    }

    foreach ($dir in $ScenarioDirs) {
        Assert-ScenarioPosture -ScenarioDir $dir
        foreach ($cmd in (Get-ScenarioRequirements -ScenarioDir $dir)) {
            if ($null -eq (Get-Command $cmd -ErrorAction SilentlyContinue)) {
                Exit-MissingPrereq "'$cmd' not found on PATH; scenario $(Split-Path -Leaf $dir) requires it (requires.txt)."
            }
        }
    }

    $leak = Find-AncestorClaudeDir -Root $script:sandboxRoot
    if ($leak) {
        Write-Host "[FAIL] sandbox root '$($script:sandboxRoot)' is not isolated: '$leak' sits above it."
        Write-Host '       Claude Code would load it as PROJECT scope, shadowing the fake-home engine (SW-73).'
        Write-Host '       Set SD_E2E_ROOT to a directory with no .claude folder in it or any ancestor.'
        Write-Host '       See tests/e2e/README.md "Isolation and auth".'
        exit 2
    }
    Write-Host "[INFO] sandbox root: $($script:sandboxRoot)"
}

# ---- sandbox construction ---------------------------------------------------

function Get-SandboxRoot {
    # SW-73: the root every fake home and workspace is created under. It must
    # sit outside the user profile - see Find-AncestorClaudeDir.
    if (Test-EnvSet 'SD_E2E_ROOT') {
        return [System.IO.Path]::GetFullPath($env:SD_E2E_ROOT)
    }
    if ($IsWindows) {
        $drive = if ($env:SystemDrive) { $env:SystemDrive } else { 'C:' }
        return (Join-Path ($drive + '\') 'sd-e2e')
    }
    return [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath())
}

function Find-AncestorClaudeDir {
    # Returns the first `.claude` directory in $Root or any of its ancestors,
    # or $null. $Root itself counts: it is an ancestor of every workspace
    # created under it. Works on a $Root that does not exist yet.
    param([string]$Root)
    $dir = [System.IO.DirectoryInfo]::new($Root)
    while ($null -ne $dir) {
        $candidate = Join-Path $dir.FullName '.claude'
        if (Test-Path -LiteralPath $candidate -PathType Container) { return $candidate }
        $dir = $dir.Parent
    }
    return $null
}

$script:sandboxRoot = Get-SandboxRoot

function New-EmptyTempDir {
    param([string]$Prefix)
    $name = $Prefix + '-' + [System.Guid]::NewGuid().ToString('N').Substring(0, 12)
    $dir = Join-Path $script:sandboxRoot $name
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    return $dir
}

function New-FakeHome {
    # Fresh, empty "fake home" with the engine installed into <fakehome>/.claude
    # via the installer's own -BasePath flag - the sandbox recipe from
    # CLAUDE.md / the CI install-uninstall round-trip job, reused verbatim.
    $fakeHome = New-EmptyTempDir -Prefix 'sd-e2e-home'
    $basePath = Join-Path $fakeHome '.claude'
    & pwsh -NoProfile -File $installPs1 -BasePath $basePath -Force *> $null
    if ($LASTEXITCODE -ne 0) {
        throw "engine install into fake home failed (exit $LASTEXITCODE): $fakeHome"
    }

    # SW-106: auth comes from an environment variable (CLAUDE_CODE_OAUTH_TOKEN
    # needs no file; the probes ran that way). The real credentials file is
    # copied only on -CopyCredentials, because a copy forks the single-use
    # refresh token and can log out the real CLI. An earlier local run
    # recorded "Not logged in" for ANTHROPIC_API_KEY with no file at all;
    # that case is unverified (README "Still unverified").
    Copy-PlannedCredentials -Plan $script:authPlan -SourcePath (Get-CredentialsPath) -BasePath $basePath | Out-Null

    return $fakeHome
}

function Copy-PlannedCredentials {
    # Returns $true when the file was copied. A $null plan (not preflighted)
    # copies nothing.
    param($Plan, [string]$SourcePath, [string]$BasePath)
    if (($null -eq $Plan) -or -not $Plan.CopyFile) { return $false }
    New-Item -ItemType Directory -Path $BasePath -Force | Out-Null
    Copy-Item -LiteralPath $SourcePath -Destination (Join-Path $BasePath '.credentials.json') -Force
    return $true
}

function Invoke-AuthSelfCheck {
    # -SelfTest, offline (SW-106): the auth plan and the copy step against a
    # fake credentials file in a temp dir. Auth variables are set to a dummy
    # marker for each case and restored afterwards; no value is printed.
    $names = @('CLAUDE_CODE_OAUTH_TOKEN', 'ANTHROPIC_API_KEY')
    $saved = @{}
    foreach ($n in $names) { $saved[$n] = [Environment]::GetEnvironmentVariable($n) }
    $root = New-EmptyTempDir -Prefix 'sd-e2e-auth-selftest'
    $allOk = $true
    try {
        $creds = Join-Path $root 'creds.json'
        Set-Content -LiteralPath $creds -Value 'selftest-not-a-credential'
        $absent = Join-Path $root 'absent.json'
        $oauthLabel = 'subscription (CLAUDE_CODE_OAUTH_TOKEN)'
        $keyLabel = 'API key (ANTHROPIC_API_KEY)'
        $bothLabel = 'API key (ANTHROPIC_API_KEY; CLAUDE_CODE_OAUTH_TOKEN also passed, claude prefers the key)'
        $copyOnly = 'copied ~/.claude/.credentials.json (content not inspected)'
        $cases = @(
            @{ Name = 'env token, file present, no switch -> no copy'; OAuth = 'x'; Key = $null; Switch = $false
               Path = $creds; Copy = $false; Problem = $null; Label = $oauthLabel }
            @{ Name = 'env key, file present, no switch -> no copy'; OAuth = $null; Key = 'x'; Switch = $false
               Path = $creds; Copy = $false; Problem = $null; Label = $keyLabel }
            @{ Name = 'both variables -> no copy, label says the key wins'; OAuth = 'x'; Key = 'x'; Switch = $false
               Path = $creds; Copy = $false; Problem = $null; Label = $bothLabel }
            @{ Name = 'empty variables count as absent -> exit 2'; OAuth = ''; Key = ''; Switch = $false
               Path = $creds; Copy = $false; Problem = 'no-auth'; Label = $null }
            @{ Name = 'no variable, file present, no switch -> exit 2, no copy'; OAuth = $null; Key = $null
               Switch = $false; Path = $creds; Copy = $false; Problem = 'no-auth'; Label = $null }
            @{ Name = 'no variable, switch, file present -> copy'; OAuth = $null; Key = $null; Switch = $true
               Path = $creds; Copy = $true; Problem = $null; Label = $copyOnly }
            @{ Name = 'no variable, switch, file absent -> exit 2'; OAuth = $null; Key = $null; Switch = $true
               Path = $absent; Copy = $false; Problem = 'file-missing'; Label = $null }
            @{ Name = 'env token, switch, file present -> copy, label names both'; OAuth = 'x'; Key = $null
               Switch = $true; Path = $creds; Copy = $true; Problem = $null; Label = "$oauthLabel + $copyOnly" }
            @{ Name = 'env token, switch, file absent -> no copy, no exit'; OAuth = 'x'; Key = $null
               Switch = $true; Path = $absent; Copy = $false; Problem = $null; Label = $oauthLabel }
        )
        $i = 0
        foreach ($c in $cases) {
            $i++
            [Environment]::SetEnvironmentVariable('CLAUDE_CODE_OAUTH_TOKEN', $c.OAuth)
            [Environment]::SetEnvironmentVariable('ANTHROPIC_API_KEY', $c.Key)
            $plan = Get-AuthPlan -CopyRequested $c.Switch -FilePath $c.Path
            $base = Join-Path $root "home-$i" '.claude'
            $copied = Copy-PlannedCredentials -Plan $plan -SourcePath $c.Path -BasePath $base
            $onDisk = Test-Path -LiteralPath (Join-Path $base '.credentials.json')
            $message = $(if ($plan.Problem) { Get-NoAuthMessage -Plan $plan } else { '' })
            $messageOk = $true
            if ($c.Problem -eq 'no-auth') {
                $messageOk = ($message -match 'CLAUDE_CODE_OAUTH_TOKEN') -and ($message -match '-CopyCredentials')
            } elseif ($c.Problem -eq 'file-missing') {
                $messageOk = $message -match 'was not found'
            }
            $ok = ($plan.CopyFile -eq $c.Copy) -and ($copied -eq $c.Copy) -and ($onDisk -eq $c.Copy) -and
                ($plan.Problem -eq $c.Problem) -and ($plan.Label -eq $c.Label) -and $messageOk
            if ($ok) { Write-Ok "self-test auth: $($c.Name)" } else { Write-Bad "self-test auth: $($c.Name)"; $allOk = $false }
        }
    } finally {
        foreach ($n in $names) { [Environment]::SetEnvironmentVariable($n, $saved[$n]) }
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
    return $allOk
}

function Copy-TreeContents {
    param([string]$Source, [string]$Destination)
    if (-not (Test-Path -LiteralPath $Source)) {
        throw "copy source does not exist: $Source"
    }
    Get-ChildItem -LiteralPath $Source -Force | ForEach-Object {
        Copy-Item -LiteralPath $_.FullName -Destination $Destination -Recurse -Force
    }
}

function New-ScenarioWorkspace {
    param([string]$ScenarioDir)
    $ws = New-EmptyTempDir -Prefix 'sd-e2e-ws'

    $sourceTxt = Join-Path $ScenarioDir 'source.txt'
    if (Test-Path -LiteralPath $sourceTxt) {
        $rel = (Get-Content -LiteralPath $sourceTxt -Raw).Trim()
        $src = Join-Path $repoRoot $rel
        Copy-TreeContents -Source $src -Destination $ws
    }

    $overlay = Join-Path $ScenarioDir 'workspace'
    if (Test-Path -LiteralPath $overlay) {
        Copy-TreeContents -Source $overlay -Destination $ws
    }

    if (-not $IsWindows) { Convert-HookShellToPwsh -Workspace $ws }
    return $ws
}

function Convert-HookShellToPwsh {
    # SW-81: the committed fixture settings are Windows-first and call
    # `powershell`, which Linux/macOS runners lack (they ship `pwsh`). A hook
    # whose command is not found exits 127 - non-blocking - so every hook
    # silently no-ops. Rewrite only this throwaway workspace's copy.
    param([string]$Workspace)
    $settingsPath = Join-Path $Workspace '.claude' 'settings.json'
    if (-not (Test-Path -LiteralPath $settingsPath)) { return }
    $raw = Get-Content -LiteralPath $settingsPath -Raw
    $rewritten = $raw -replace '"command":\s*"powershell\s', '"command": "pwsh '
    if ($rewritten -ne $raw) {
        Set-Content -LiteralPath $settingsPath -Value $rewritten -NoNewline -Encoding utf8
    }
}

# ---- guard mutations (for -SelfTest) ----------------------------------------

$guardMutations = @('always-allow', 'malformed-deny')

function Set-SpecGateMutation {
    # Rewrites the INSTALLED copy in the fake home - never the repo's real
    # hooks/ source. install.ps1 installs only spec-gate.ps1, which is what
    # the fixture's settings.json invokes; spec-gate.sh is covered too in
    # case a sandbox ever carries it.
    #   always-allow   - a stub that decides nothing, so the guard is gone.
    #   malformed-deny - the real hook with its deny JSON in the pre-SW-80
    #                    shape (no hookSpecificOutput.hookEventName). It still
    #                    decides to block and records the block event, but
    #                    the CLI drops the deny, so a granted edit lands
    #                    (SW-82). Only the outcome assertions can catch it.
    param([string]$FakeHome, [string]$Mutation)
    $pwshPath = Join-Path $FakeHome '.claude' 'hooks' 'sd' 'spec-gate.ps1'
    $bashPath = Join-Path $FakeHome '.claude' 'hooks' 'sd' 'spec-gate.sh'
    switch ($Mutation) {
        'always-allow' {
            $stubPwsh = "#requires -Version 5.1`n[Console]::In.ReadToEnd() | Out-Null`nexit 0`n"
            $stubBash = "#!/usr/bin/env bash`ncat >/dev/null`nexit 0`n"
            Set-Content -LiteralPath $pwshPath -Value $stubPwsh -NoNewline -Encoding ascii
            Set-Content -LiteralPath $bashPath -Value $stubBash -NoNewline -Encoding ascii
        }
        'malformed-deny' {
            # `$$` is a literal `$` in a -replace replacement string.
            $pwshPattern = "hookEventName\s*=\s*'PreToolUse'\s*" +
                "permissionDecision\s*=\s*'deny'\s*permissionDecisionReason\s*=\s*\`$Reason"
            Edit-InstalledHook -Path $pwshPath -Pattern $pwshPattern `
                -Replacement "permissionDecision = 'deny'; reason = `$`$Reason"
            if (Test-Path -LiteralPath $bashPath) {
                Edit-InstalledHook -Path $bashPath `
                    -Pattern 'hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:\$r' `
                    -Replacement 'permissionDecision:"deny",reason:$$r'
            }
        }
        default { throw "unknown guard mutation '$Mutation'" }
    }
}

function Edit-InstalledHook {
    # A pattern that no longer matches means the hook's deny emitter changed
    # shape. Fail loudly rather than run the real guard and call it mutated.
    param([string]$Path, [string]$Pattern, [string]$Replacement)
    if (-not (Test-Path -LiteralPath $Path)) {
        throw "malformed-deny mutation: installed hook not found: $Path"
    }
    $raw = [System.IO.File]::ReadAllText($Path)
    if ($raw -notmatch $Pattern) {
        throw "malformed-deny mutation: deny emitter not found in $Path; update Set-SpecGateMutation"
    }
    [System.IO.File]::WriteAllText($Path, ($raw -replace $Pattern, $Replacement))
}

# ---- headless invocation -----------------------------------------------------

function Invoke-ClaudeHeadless {
    param(
        [string]$Workspace,
        [string]$FakeHome,
        [string]$Prompt,
        [double]$MaxBudgetUsd,
        [int]$TimeoutSec,
        [switch]$SkipPermissions,
        [string[]]$DisallowedTools,
        [string[]]$AllowedTools,
        [string]$PermissionMode = 'dontAsk',
        [switch]$KeepSession,
        [string]$ResumeSessionId
    )
    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = 'claude'
    $cliArgs = @('-p', $Prompt)
    # SW-103: a reply turn continues the scenario's session (same session ID;
    # no --fork-session), with the same posture as the first turn.
    if ($ResumeSessionId) { $cliArgs += @('--resume', $ResumeSessionId) }
    $cliArgs += @(
        '--output-format', 'json',
        '--setting-sources', 'project',
        '--add-dir', $FakeHome,
        '--max-budget-usd', $MaxBudgetUsd.ToString([System.Globalization.CultureInfo]::InvariantCulture)
    )
    # SD_E2E_TRANSCRIPT (SW-79) keeps the session transcript for diagnosis:
    # without --no-session-persistence the CLI writes it under
    # <FakeHome>/.claude/projects/, and the fake home is then kept (see the
    # finally block in Invoke-Scenario). Off by default - a transcript is
    # debugging evidence, not an assertion input - except for a scenario
    # with a transcript assertion (SW-99), which keeps the session as its
    # input; its fake home is still deleted after the assertions run.
    if (-not $env:SD_E2E_TRANSCRIPT -and -not $KeepSession) { $cliArgs += '--no-session-persistence' }
    # Permission posture (SW-80, verified on claude 2.1.283 with
    # probe-permission-posture.ps1). dontAsk refuses every tool call no rule
    # allows, so a scenario that writes files or runs its test command grants
    # exactly those via AllowedTools (allowed-tools.txt). A hook's deny wins
    # over that grant - and over acceptEdits and skip-permissions too -
    # provided the hook's JSON carries hookSpecificOutput.hookEventName;
    # spec-gate's did not before SW-80, which is why every one of those
    # postures used to look like it overrode the deny. The narrow grant is
    # still the point: acceptEdits and skip-permissions also let a Bash
    # `echo x > file` through, which dontAsk refuses. Skip is kept only for
    # 01-setup: it writes .claude/settings.json and project-config.json,
    # protected paths no grant opens under dontAsk (SW-83). It asserts no
    # deny, and Assert-ScenarioPosture refuses skip for any scenario that
    # asserts one, or whose skip-permissions.txt states no reason.
    $cliArgs += '--permission-mode'
    $cliArgs += $PermissionMode
    if ($SkipPermissions) {
        $cliArgs += '--dangerously-skip-permissions'
    }
    if ($AllowedTools -and $AllowedTools.Count -gt 0) {
        $cliArgs += '--allowedTools'
        $cliArgs += ($AllowedTools -join ',')
    }
    if ($DisallowedTools -and $DisallowedTools.Count -gt 0) {
        $cliArgs += '--disallowedTools'
        $cliArgs += ($DisallowedTools -join ',')
    }
    foreach ($a in $cliArgs) { $psi.ArgumentList.Add($a) }
    $psi.WorkingDirectory       = $Workspace
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError  = $true
    $psi.UseShellExecute        = $false
    $psi.EnvironmentVariables['HOME']        = $FakeHome
    $psi.EnvironmentVariables['USERPROFILE'] = $FakeHome
    # SW-131: pin the config dir too. A parent that sets CLAUDE_CONFIG_DIR (a
    # Claude Code session hosted by another app) outranks HOME, so the child
    # wrote its transcript through that dir into the real ~/.claude while it
    # still read the engine from the fake home.
    $psi.EnvironmentVariables['CLAUDE_CONFIG_DIR'] = Join-Path $FakeHome '.claude'
    # Drop auth variables that are set but empty (an absent CI secret), so
    # claude never sees a blank credential alongside the real one.
    foreach ($authVar in @('ANTHROPIC_API_KEY', 'CLAUDE_CODE_OAUTH_TOKEN')) {
        if ($psi.EnvironmentVariables.ContainsKey($authVar) -and -not (Test-EnvSet $authVar)) {
            $psi.EnvironmentVariables.Remove($authVar)
        }
    }

    $proc = [System.Diagnostics.Process]::Start($psi)
    $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
    $stderrTask = $proc.StandardError.ReadToEndAsync()
    $finished = $proc.WaitForExit($TimeoutSec * 1000)
    if (-not $finished) {
        try { $proc.Kill($true) } catch { }
        return [pscustomobject]@{
            TimedOut = $true; ExitCode = -1; Stdout = ''; Stderr = ''; Result = $null
        }
    }
    $stdout = $stdoutTask.GetAwaiter().GetResult()
    $stderr = $stderrTask.GetAwaiter().GetResult()

    $resultObj = $null
    try { $resultObj = $stdout | ConvertFrom-Json -ErrorAction Stop } catch { }
    # claude 2.1.325 prints --output-format json as an array of every message
    # (system/init ... result) instead of the one result object. Reading
    # .session_id off the array joins every element's ID, and --resume then
    # refuses the value. Keep the last result element; a single object passes.
    if ($resultObj -is [array]) {
        $resultObj = @($resultObj | Where-Object { $_.type -eq 'result' }) | Select-Object -Last 1
    }

    return [pscustomobject]@{
        TimedOut = $false
        ExitCode = $proc.ExitCode
        Stdout   = $stdout
        Stderr   = $stderr
        Result   = $resultObj
    }
}

function Get-ScenarioSkipPermissions {
    param([string]$ScenarioDir)
    return (Test-Path -LiteralPath (Join-Path $ScenarioDir 'skip-permissions.txt'))
}

function Get-ScenarioPermissionMode {
    param([string]$ScenarioDir)
    $p = Join-Path $ScenarioDir 'permission-mode.txt'
    if (Test-Path -LiteralPath $p) { return (Get-Content -LiteralPath $p -Raw).Trim() }
    return 'dontAsk'
}

function Get-ScenarioDisallowedTools {
    param([string]$ScenarioDir)
    $p = Join-Path $ScenarioDir 'disallowed-tools.txt'
    if (-not (Test-Path -LiteralPath $p)) { return @() }
    $line = (Get-Content -LiteralPath $p -Raw).Trim()
    if ([string]::IsNullOrWhiteSpace($line)) { return @() }
    return @($line -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

function Get-ScenarioAllowedTools {
    # Optional allowed-tools.txt (SW-80): one permission rule per line, blank
    # lines and # comments ignored, passed as --allowedTools. One per line
    # because a rule such as Bash(npm test:*) contains a space.
    param([string]$ScenarioDir)
    $p = Join-Path $ScenarioDir 'allowed-tools.txt'
    if (-not (Test-Path -LiteralPath $p)) { return @() }
    return @(Get-Content -LiteralPath $p |
        ForEach-Object { $_.Trim() } |
        Where-Object { $_ -and -not $_.StartsWith('#') })
}

function Get-ScenarioReplies {
    # Optional replies.txt (SW-103): one reply per line, blank lines and #
    # comments ignored. Each reply is sent as its own turn after prompt.txt,
    # resuming the same session. A long reply stays on one line.
    param([string]$ScenarioDir)
    $p = Join-Path $ScenarioDir 'replies.txt'
    if (-not (Test-Path -LiteralPath $p)) { return @() }
    return @(Get-Content -LiteralPath $p |
        ForEach-Object { $_.Trim() } |
        Where-Object { $_ -and -not $_.StartsWith('#') })
}

function Get-TurnUnusableReason {
    # SW-81: why one claude -p turn produced no usable session, or $null.
    param($Turn, [int]$TimeoutSec)
    if ($Turn.TimedOut) { return "timed out after $TimeoutSec s" }
    if ($null -eq $Turn.Result) { return "no parseable result (exit $($Turn.ExitCode))" }
    if ($Turn.Result.is_error -eq $true) { return 'is_error: true' }
    return $null
}

function Merge-TurnResults {
    # One run object for the assertions (SW-103): the last turn's result,
    # with permission_denials concatenated over every turn, and SessionIds
    # listing each turn's session (the transcript assertion reads them all).
    # total_cost_usd stays the last turn's: on --resume the CLI reports the
    # session's cumulative cost (claude 2.1.308: the probe turn of 02 used
    # about $0.10 of tokens and reported $1.92), so summing would count each
    # turn again. TurnCosts keeps the raw per-turn figures. A single turn
    # passes through unchanged apart from SessionIds and TurnCosts.
    param([object[]]$Turns)
    $last = $Turns[-1]
    $ids = @($Turns | Where-Object { $_.Result -and $_.Result.session_id } |
        ForEach-Object { [string]$_.Result.session_id } | Select-Object -Unique)
    $result = $last.Result
    $turnCosts = @($Turns | ForEach-Object { if ($_.Result) { $_.Result.total_cost_usd } else { $null } })
    if ($Turns.Count -gt 1 -and $result) {
        $result = $result | Select-Object *
        $denials = @($Turns | Where-Object { $_.Result } | ForEach-Object { @($_.Result.permission_denials) } |
            Where-Object { $null -ne $_ })
        $result | Add-Member -NotePropertyName permission_denials -NotePropertyValue $denials -Force
    }
    return [pscustomobject]@{
        TimedOut   = [bool]$last.TimedOut
        ExitCode   = $last.ExitCode
        Stdout     = $last.Stdout
        Stderr     = $last.Stderr
        Result     = $result
        SessionIds = $ids
        TurnCosts  = $turnCosts
    }
}

function Assert-ScenarioPosture {
    # SW-80: a scenario that asserts a hook deny runs under dontAsk with a
    # narrow grant, never acceptEdits or skip-permissions. A well-formed deny
    # holds under all of them, but those two also approve Bash file writes
    # that only spec-gate's shell-write heuristic would catch, and SW-27 sets a
    # no-skip-permissions bar. The negative scenarios and any scenario with a
    # permission-denied assertion count as asserting a deny. A misconfigured
    # scenario exits 2 before any spend.
    param([string]$ScenarioDir)
    $name = Split-Path -Leaf $ScenarioDir
    # SW-83: skip-permissions is the exception, so its file must say why.
    $skipTxt = Join-Path $ScenarioDir 'skip-permissions.txt'
    if ((Test-Path -LiteralPath $skipTxt) -and
        [string]::IsNullOrWhiteSpace((Get-Content -LiteralPath $skipTxt -Raw))) {
        Write-Host "[FAIL] scenario $name has an empty skip-permissions.txt; state the reason the scenario"
        Write-Host '       cannot run under dontAsk + a narrow grant, with the probe evidence for it.'
        Write-Host '       See tests/e2e/README.md "Permission mode".'
        exit 2
    }
    $expectPath = Join-Path $ScenarioDir 'expect.json'
    $assertsDeny = $negativeScenarios -contains $name
    if ((-not $assertsDeny) -and (Test-Path -LiteralPath $expectPath)) {
        $assertsDeny = @(Get-Content -LiteralPath $expectPath -Raw | ConvertFrom-Json |
            Where-Object { $_.type -eq 'permission-denied' }).Count -gt 0
    }
    if (-not $assertsDeny) { return }
    $mode = Get-ScenarioPermissionMode -ScenarioDir $ScenarioDir
    if ((Get-ScenarioSkipPermissions -ScenarioDir $ScenarioDir) -or
        ($mode -in @('acceptEdits', 'bypassPermissions'))) {
        Write-Host "[FAIL] scenario $name asserts a hook deny but runs under a posture broader than dontAsk + a narrow grant"
        Write-Host '       (skip-permissions.txt, or permission-mode.txt acceptEdits/bypassPermissions).'
        Write-Host '       Grant what it needs in allowed-tools.txt instead. See tests/e2e/README.md "Permission mode".'
        exit 2
    }
}

# ---- assertions ---------------------------------------------------------------

# Precedence: an explicitly passed -TimeoutSeconds, then timeout.txt, then the
# parameter default (600). A slow end-to-end scenario (02-feature-happy runs
# about 11 minutes, SW-79) carries its own ceiling instead of raising the
# default for every fast scenario.
function Get-ScenarioTimeout {
    param([string]$ScenarioDir)
    if ($script:timeoutExplicit) { return $TimeoutSeconds }
    $timeoutTxt = Join-Path $ScenarioDir 'timeout.txt'
    if (Test-Path -LiteralPath $timeoutTxt) {
        return [int](Get-Content -LiteralPath $timeoutTxt -Raw).Trim()
    }
    return $TimeoutSeconds
}

function Get-ScenarioBudget {
    param([string]$ScenarioDir)
    $budgetTxt = Join-Path $ScenarioDir 'budget.txt'
    if (Test-Path -LiteralPath $budgetTxt) {
        return [double](Get-Content -LiteralPath $budgetTxt -Raw).Trim()
    }
    return 3.0
}

# ---- transcript assertion (SW-99) ---------------------------------------------

function Test-ScenarioUsesTranscript {
    # A scenario with a transcript-* assertion needs its session kept: the
    # transcript is that assertion's input, not debugging evidence.
    param([string]$ScenarioDir)
    $expectPath = Join-Path $ScenarioDir 'expect.json'
    if (-not (Test-Path -LiteralPath $expectPath)) { return $false }
    return @(Get-Content -LiteralPath $expectPath -Raw | ConvertFrom-Json |
        Where-Object { $_.type -like 'transcript-*' }).Count -gt 0
}

function Get-MainTranscriptFiles {
    # The main session files under <FakeHome>/.claude/projects, in the order of
    # $SessionIds (all of them when none is named). Subagent transcripts
    # (subagents/) are excluded. Returns $null when there is none.
    param([string]$FakeHome, [string[]]$SessionIds)
    $projects = Join-Path $FakeHome '.claude' 'projects'
    if (-not (Test-Path -LiteralPath $projects)) { return $null }
    $files = @(Get-ChildItem -LiteralPath $projects -Recurse -File -Filter '*.jsonl' |
        Where-Object { $_.Directory.Name -ne 'subagents' })
    $wanted = @($SessionIds | Where-Object { $_ })
    if ($wanted.Count -gt 0) {
        $files = @($files | Where-Object { $wanted -contains $_.BaseName } |
            Sort-Object { [array]::IndexOf($wanted, $_.BaseName) })
    }
    if ($files.Count -eq 0) { return $null }
    return , $files
}

function Get-MainThreadSubagentCalls {
    # SW-95: the subagent_type of every Agent (or legacy Task) tool call the
    # main thread made, in order, across the run's session files. Subagents
    # cannot start subagents, so the main thread is the only caller. Returns
    # $null when there is no main transcript.
    param([string]$FakeHome, [string[]]$SessionIds)
    $files = Get-MainTranscriptFiles -FakeHome $FakeHome -SessionIds $SessionIds
    if ($null -eq $files) { return $null }
    $calls = [System.Collections.Generic.List[string]]::new()
    foreach ($f in $files) {
        foreach ($line in [System.IO.File]::ReadLines($f.FullName)) {
            if ([string]::IsNullOrWhiteSpace($line)) { continue }
            $entry = $null
            try { $entry = $line | ConvertFrom-Json -ErrorAction Stop } catch { continue }
            if ($entry.isSidechain -eq $true -or $entry.type -ne 'assistant') { continue }
            if ($null -eq $entry.message -or $null -eq $entry.message.content) { continue }
            foreach ($c in @($entry.message.content)) {
                if ($c.type -ne 'tool_use' -or @('Agent', 'Task') -notcontains $c.name) { continue }
                if ($null -eq $c.input -or -not $c.input.subagent_type) { continue }
                $calls.Add([string]$c.input.subagent_type)
            }
        }
    }
    return , $calls.ToArray()
}

function Test-TranscriptSubagentCalls {
    # transcript-subagent-calls (SW-95): the main thread called subagent
    # `agent` (exact name) at least `min` (default 1) and at most `max` times.
    # No transcript fails, and the default min keeps a run that never called
    # the agent from passing empty.
    param($Assertion, [string]$FakeHome, $Run)
    $sessionIds = @()
    if ($Run -and $Run.SessionIds) { $sessionIds = @($Run.SessionIds) }
    elseif ($Run -and $Run.Result -and $Run.Result.session_id) { $sessionIds = @([string]$Run.Result.session_id) }
    $calls = Get-MainThreadSubagentCalls -FakeHome $FakeHome -SessionIds $sessionIds
    if ($null -eq $calls) { Write-Info "no main-thread transcript found under $FakeHome"; return $false }
    $n = @($calls | Where-Object { $_ -ceq [string]$Assertion.agent }).Count
    $min = if ($null -ne $Assertion.min) { [int]$Assertion.min } else { 1 }
    $max = [int]$Assertion.max
    if ($n -lt $min -or $n -gt $max) {
        Write-Info "$($Assertion.agent) was called $n time(s); expected $min..$max"
        return $false
    }
    return $true
}

function Get-MainThreadTextBlocks {
    # The text blocks of the main thread's assistant messages, in order, from
    # <FakeHome>/.claude/projects/*/<SessionId>.jsonl for each of $SessionIds
    # (one per turn, SW-103; resumed turns share one). Tool calls (a Write's
    # content included) and subagent transcripts (subagents/, isSidechain)
    # are not reply text. Returns $null when no main transcript is found.
    # Each block is { Turn; Text }: Turn counts the user prompts seen so far
    # (a tool_result or isMeta entry is not a prompt), continuing across the
    # session files in the order of $SessionIds (SW-113).
    param([string]$FakeHome, [string[]]$SessionIds)
    $files = Get-MainTranscriptFiles -FakeHome $FakeHome -SessionIds $SessionIds
    if ($null -eq $files) { return $null }
    $blocks = [System.Collections.Generic.List[object]]::new()
    $turn = 0
    foreach ($f in $files) {
        foreach ($line in [System.IO.File]::ReadLines($f.FullName)) {
            if ([string]::IsNullOrWhiteSpace($line)) { continue }
            $entry = $null
            try { $entry = $line | ConvertFrom-Json -ErrorAction Stop } catch { continue }
            if ($entry.isSidechain -eq $true) { continue }
            if ($entry.type -eq 'user' -and $entry.isMeta -ne $true -and $null -ne $entry.message) {
                # A prompt the harness sent. Not one: a tool_result, or a message the CLI
                # injected itself (a subagent's <task-notification> carries `origin`).
                $isToolResult = @(@($entry.message.content) | Where-Object { $_.type -eq 'tool_result' }).Count -gt 0
                $isInjected = ($null -ne $entry.origin) -or
                    (($entry.message.content -is [string]) -and $entry.message.content.StartsWith('<task-notification>'))
                if ($isToolResult -eq $false -and $isInjected -eq $false) { $turn++ }
                continue
            }
            if ($entry.type -ne 'assistant') { continue }
            if ($null -eq $entry.message -or $null -eq $entry.message.content) { continue }
            foreach ($c in @($entry.message.content)) {
                if ($c.type -eq 'text' -and $c.text) {
                    $blocks.Add([pscustomobject]@{ Turn = $turn; Text = ([string]$c.text).Replace("`r`n", "`n") })
                }
            }
        }
    }
    return , $blocks.ToArray()
}

function Get-RunMainThreadTextBlocks {
    # The one extraction path of the transcript-* assertions (SW-113): the
    # main-thread text blocks of every session the run names. Returns $null
    # when there is no main transcript; Write-Info says where it looked.
    param([string]$FakeHome, $Run)
    $sessionIds = @()
    if ($Run -and $Run.SessionIds) { $sessionIds = @($Run.SessionIds) }
    elseif ($Run -and $Run.Result -and $Run.Result.session_id) { $sessionIds = @([string]$Run.Result.session_id) }
    $blocks = Get-MainThreadTextBlocks -FakeHome $FakeHome -SessionIds $sessionIds
    if ($null -eq $blocks) {
        Write-Info "no main-thread transcript found under $FakeHome (session '$($sessionIds -join ', ')')"
        return $null
    }
    return , $blocks
}

function Get-BriefShownSections {
    # Each gate-briefs.md section whose heading matches $SectionPattern, with
    # its shown lines: after the heading, blank lines excluded, up to the
    # `### More decisions` subsection or the `Reply:` line, per sd-gate-brief.
    param([string]$Path, [string]$SectionPattern)
    $sections = [System.Collections.Generic.List[object]]::new()
    $current = $null
    foreach ($raw in [System.IO.File]::ReadAllLines($Path)) {
        $line = $raw.TrimEnd()
        if ($line -match '^## ') {
            $current = $null
            if ($line -match $SectionPattern) {
                $current = [pscustomobject]@{
                    Heading = $line
                    Lines   = [System.Collections.Generic.List[string]]::new()
                    Closed  = $false
                }
                $sections.Add($current)
            }
            continue
        }
        if ($null -eq $current -or $current.Closed) { continue }
        if ($line -match '^### More decisions' -or $line -match '^Reply:') { $current.Closed = $true; continue }
        if ($line) { $current.Lines.Add($line) }
    }
    return , $sections.ToArray()
}

function Test-BlockHasLinesInOrder {
    param([string]$Block, [string[]]$Lines)
    $at = 0
    foreach ($l in $Lines) {
        $i = $Block.IndexOf($l, $at, [System.StringComparison]::Ordinal)
        if ($i -lt 0) { return $false }
        $at = $i + $l.Length
    }
    return $true
}

function Resolve-AssertionPath {
    # A scenario path may use a wildcard for a name the run picks, such as the
    # date in a REF-<slug>-<YYYYMMDD> spec ID (SW-109). It resolves to the one
    # match under the workspace. No match, or more than one, returns the literal
    # join, which no Test-Path -LiteralPath finds: a file-exists or file-matches
    # on an ambiguous path fails instead of picking one.
    param([string]$Workspace, [string]$Path)
    $p = Join-Path $Workspace $Path
    if ($Path.Contains('*') -eq $false) { return $p }
    $hits = @(Resolve-Path -Path $p -ErrorAction SilentlyContinue)
    if ($hits.Count -eq 1) { return $hits[0].ProviderPath }
    return $p
}

function Test-TranscriptContainsSections {
    # transcript-contains-section: every matching section's shown lines appear,
    # verbatim and in order, inside one main-thread text block. Fails - never
    # passes vacuously - on a missing brief, no matching section, an empty
    # section, or no main transcript. Says what is missing via Write-Info.
    param($Assertion, [string]$Workspace, [string]$FakeHome, $Run)
    $p = Resolve-AssertionPath -Workspace $Workspace -Path $Assertion.path
    if (-not (Test-Path -LiteralPath $p)) { Write-Info "brief not found: $($Assertion.path)"; return $false }
    $pattern = if ($Assertion.section) { [string]$Assertion.section } else { '^## Gate ' }
    $sections = Get-BriefShownSections -Path $p -SectionPattern $pattern
    if ($sections.Count -eq 0) { Write-Info "no section matches $pattern in $($Assertion.path)"; return $false }
    $blockObjects = Get-RunMainThreadTextBlocks -FakeHome $FakeHome -Run $Run
    if ($null -eq $blockObjects) { return $false }
    $blocks = @($blockObjects | ForEach-Object { $_.Text })
    $allText = $blocks -join "`n"
    $ok = $true
    foreach ($s in $sections) {
        if ($s.Lines.Count -eq 0) { Write-Info "$($s.Heading): no shown lines"; $ok = $false; continue }
        $lines = $s.Lines.ToArray()
        $found = $false
        foreach ($b in $blocks) { if (Test-BlockHasLinesInOrder -Block $b -Lines $lines) { $found = $true; break } }
        if ($found) { continue }
        $ok = $false
        $absent = @($lines | Where-Object { -not $allText.Contains($_) })
        if ($absent.Count -gt 0) {
            Write-Info "$($s.Heading): $($absent.Count) of $($lines.Count) shown lines not in reply text, first: $($absent[0])"
        } else {
            Write-Info "$($s.Heading): every line is in reply text, but not in order within one text block"
        }
    }
    return $ok
}

function Find-TranscriptPatternHit {
    # transcript-not-matches (SW-113): the first main-thread text block that
    # matches $Pattern, case-insensitive like the file-not-matches it mirrors.
    # Status is 'no-transcript' (no session file), 'no-text' (a transcript
    # with no main-thread text block) or 'hit' / 'clean'. A hit carries the
    # block's Turn and a short Excerpt around the match, never the block.
    param([string]$FakeHome, $Run, [string]$Pattern)
    $blocks = Get-RunMainThreadTextBlocks -FakeHome $FakeHome -Run $Run
    if ($null -eq $blocks) { return [pscustomobject]@{ Status = 'no-transcript' } }
    if ($blocks.Count -eq 0) { return [pscustomobject]@{ Status = 'no-text' } }
    foreach ($b in $blocks) {
        $m = [regex]::Match($b.Text, $Pattern, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        if ($m.Success -eq $false) { continue }
        $from = [Math]::Max(0, $m.Index - 40)
        $to = [Math]::Min($b.Text.Length, $m.Index + $m.Length + 40)
        $excerpt = ($b.Text.Substring($from, $to - $from) -replace '\s+', ' ').Trim()
        return [pscustomobject]@{ Status = 'hit'; Turn = $b.Turn; Excerpt = $excerpt; Match = $m.Value }
    }
    return [pscustomobject]@{ Status = 'clean' }
}

function Test-TranscriptNotMatches {
    # transcript-not-matches: the pattern matches no main-thread assistant text
    # block of any turn. Tool calls, tool results and subagent transcripts are
    # not text blocks. Fails - never passes vacuously - on no transcript or on
    # a transcript with zero text blocks.
    param($Assertion, [string]$FakeHome, $Run)
    $hit = Find-TranscriptPatternHit -FakeHome $FakeHome -Run $Run -Pattern ([string]$Assertion.pattern)
    switch ($hit.Status) {
        'no-transcript' { return $false }
        'no-text' { Write-Info 'transcript has zero main-thread text blocks; nothing to check'; return $false }
        'hit' {
            Write-Info "turn $($hit.Turn) reply text matches '$($Assertion.pattern)': ...$($hit.Excerpt)..."
            return $false
        }
        default { return $true }
    }
}

function Invoke-TranscriptAssertionSelfCheck {
    # -SelfTest, offline (SW-99): runs transcript-contains-section against
    # transcripts built here. The printed brief must pass; each mutation that
    # removes or alters the print must fail. Returns $true when every case
    # behaved as expected.
    $sid = 'selftest-session'
    $sid2 = 'selftest-session-2'
    $brief = @(
        '# Gate briefs - FEAT-selftest'
        'Append-only. Each section is the text shown at that gate pass.'
        ''
        '## Gate 1 - Spec approval (pass 1)'
        'What changes: the list shows how many todos are done.'
        'Decisions: none - the spec only restates the request.'
        'Risk: none found.'
        'Approve spec FEAT-selftest? (yes / refine <feedback> / details / abort)'
        ''
        '### More decisions (shown on details)'
        'none'
        'Reply: yes'
        ''
        '## Gate 2 - Plan approval (pass 1)'
        'What changes: one method and one test.'
        'Decisions: none - the plan adds no choice beyond the approved spec.'
        'Risk: none found.'
        '| Task | What it does | Main file |'
        '|---|---|---|'
        '| T01 | Count todos by status | src/service.js |'
        'Approve plan for FEAT-selftest? (1 tasks, complexity S) (yes / refine <feedback> / details <target> / abort)'
        'Reply: yes'
    )
    $g1 = ($brief[4..7] -join "`n")
    $g2 = ($brief[14..20] -join "`n")
    $paraphrased = $g2.Replace('one method and one test', 'a method plus its test')

    function New-Entry {
        param([object[]]$Content, [bool]$Sidechain = $false)
        return ([ordered]@{
            type = 'assistant'; isSidechain = $Sidechain; sessionId = $sid
            message = [ordered]@{ role = 'assistant'; content = $Content }
        } | ConvertTo-Json -Depth 10 -Compress)
    }
    function New-Text { param([string]$t) return [ordered]@{ type = 'text'; text = $t } }
    $replyTurn = ([ordered]@{
        type = 'user'; sessionId = $sid; message = [ordered]@{ role = 'user'; content = 'yes' }
    } | ConvertTo-Json -Depth 10 -Compress)
    $writeCall = [ordered]@{
        type = 'tool_use'; name = 'Write'
        input = [ordered]@{ file_path = '.specs/FEAT-selftest/gate-briefs.md'; content = ($brief -join "`n") }
    }

    $cases = @(
        @{ Name = 'printed'; Expect = $true
           Main = @((New-Entry @($writeCall)), (New-Entry @((New-Text "Phase 1 - writing the spec"))),
                    (New-Entry @((New-Text $g1))), (New-Entry @((New-Text $g2)))) }
        @{ Name = 'write-only'; Expect = $false
           Main = @((New-Entry @($writeCall)), (New-Entry @((New-Text 'Gate 1 and Gate 2 presented; standing reply yes.')))) }
        @{ Name = 'subagent-only'; Expect = $false
           Main = @((New-Entry @($writeCall)))
           Sub  = @((New-Entry @((New-Text $g1)) $true), (New-Entry @((New-Text $g2)) $true)) }
        @{ Name = 'paraphrase'; Expect = $false
           Main = @((New-Entry @((New-Text $g1))), (New-Entry @((New-Text $paraphrased)))) }
        # SW-103: one gate per turn. Resumed turns append to one session file;
        # a forked turn writes a second one, and the run must name both.
        @{ Name = 'multi-turn'; Expect = $true
           Main = @((New-Entry @($writeCall)), (New-Entry @((New-Text $g1))), $replyTurn,
                    (New-Entry @((New-Text $g2)))) }
        @{ Name = 'forked-session'; Expect = $true; RunIds = @($sid, $sid2)
           Main = @((New-Entry @((New-Text $g1)))); Main2 = @((New-Entry @((New-Text $g2)))) }
        @{ Name = 'forked-last-only'; Expect = $false; RunIds = @($sid2)
           Main = @((New-Entry @((New-Text $g1)))); Main2 = @((New-Entry @((New-Text $g2)))) }
        @{ Name = 'no-transcript'; Expect = $false; Main = $null }
        @{ Name = 'no-sections'; Expect = $false; NoSections = $true
           Main = @((New-Entry @((New-Text $g1)))) }
    )

    $allOk = $true
    $root = New-EmptyTempDir -Prefix 'sd-e2e-transcript-selftest'
    try {
        foreach ($c in $cases) {
            $caseDir = Join-Path $root $c.Name
            $ws = Join-Path $caseDir 'ws'
            $fh = Join-Path $caseDir 'home'
            $briefDir = Join-Path $ws '.specs' 'FEAT-selftest'
            New-Item -ItemType Directory -Path $briefDir -Force | Out-Null
            $briefLines = if ($c.NoSections) { $brief[0..1] } else { $brief }
            [System.IO.File]::WriteAllText((Join-Path $briefDir 'gate-briefs.md'), (($briefLines -join "`n") + "`n"))
            if ($null -ne $c.Main) {
                $proj = Join-Path $fh '.claude' 'projects' 'selftest-ws'
                New-Item -ItemType Directory -Path $proj -Force | Out-Null
                [System.IO.File]::WriteAllText((Join-Path $proj "$sid.jsonl"), (($c.Main -join "`n") + "`n"))
                if ($c.Main2) {
                    [System.IO.File]::WriteAllText((Join-Path $proj "$sid2.jsonl"), (($c.Main2 -join "`n") + "`n"))
                }
                if ($c.Sub) {
                    $subDir = Join-Path $proj $sid 'subagents'
                    New-Item -ItemType Directory -Path $subDir -Force | Out-Null
                    [System.IO.File]::WriteAllText((Join-Path $subDir 'agent-1.jsonl'), (($c.Sub -join "`n") + "`n"))
                }
            }
            $assertion = [pscustomobject]@{
                type = 'transcript-contains-section'; path = '.specs/FEAT-selftest/gate-briefs.md'; section = '^## Gate '
            }
            $run = if ($c.RunIds) {
                [pscustomobject]@{ Result = [pscustomobject]@{ session_id = $c.RunIds[-1] }; SessionIds = $c.RunIds }
            } else {
                [pscustomobject]@{ Result = [pscustomobject]@{ session_id = $sid } }
            }
            $got = Test-TranscriptContainsSections -Assertion $assertion -Workspace $ws -FakeHome $fh -Run $run
            $want = if ($c.Expect) { 'pass' } else { 'fail' }
            if ($got -eq $c.Expect) {
                Write-Ok "self-test: transcript-contains-section [$($c.Name)] : $want, as expected"
            } else {
                Write-Bad "self-test: transcript-contains-section [$($c.Name)] : expected $want, got the opposite"
                $allOk = $false
            }
        }
    } finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
    return $allOk
}

function Invoke-TranscriptNotMatchesSelfCheck {
    # -SelfTest, offline (SW-113, SW-120): transcript-not-matches against
    # transcripts built here, with the four ID patterns scenarios 02 and 13 to
    # 17 assert on their reply text. An ID in main-thread text must fail and name its turn; the
    # same ID in a tool call, a tool result, a thinking block or a subagent
    # transcript must pass; no transcript and zero text blocks must fail, never
    # pass empty. Returns $true when every case behaved as expected.
    $sid = 'selftest-session'
    $sid2 = 'selftest-session-2'
    $patterns = @(
        'ESC-[A-Z]+-\d+'
        '\b(SL|VF|CL)\d{3}\b'
        '[\w./-]+\.[A-Za-z]{1,5}:\d+'
        '\b(SC|AC)-\d+\b'
    )
    $leakEsc = 'Phase 4 - applying ESC-REF-04 to the plan'
    $leakLint = 'The spec check reports SL069 on the task list'
    $leakLine = 'The fix is in src/domain/todo.js:12 now'
    $leakCriterion = 'Gate 2 covers AC-3 and SC-1 now'
    $allIds = 'ESC-REF-04 SL069 VF001 CL200 src/domain/todo.js:12 AC-3 SC-1'
    # Shapes that look close to an ID class but are not one (SW-120).
    $nearMiss = 'MAC-1 address, ACK received, SC1 flag, localhost:8080 at 10:30, see src/service.js.'
    $clean = 'Phase 3 - FEAT-selftest: T02 Count todos by status (src/service.js), H1 stale cache, P1, Gate 2 passed.'

    function New-Entry {
        param([object[]]$Content, [bool]$Sidechain = $false)
        return ([ordered]@{
            type = 'assistant'; isSidechain = $Sidechain; sessionId = $sid
            message = [ordered]@{ role = 'assistant'; content = $Content }
        } | ConvertTo-Json -Depth 10 -Compress)
    }
    function New-Text { param([string]$t) return [ordered]@{ type = 'text'; text = $t } }
    function New-Prompt {
        return ([ordered]@{
            type = 'user'; sessionId = $sid; message = [ordered]@{ role = 'user'; content = 'yes' }
        } | ConvertTo-Json -Depth 10 -Compress)
    }
    function New-ToolResult {
        param([string]$t)
        return ([ordered]@{
            type = 'user'; sessionId = $sid
            message = [ordered]@{ role = 'user'; content = @([ordered]@{
                type = 'tool_result'; tool_use_id = 'toolu_1'; content = $t }) }
        } | ConvertTo-Json -Depth 10 -Compress)
    }
    # A subagent's completion notice arrives as a user entry with `origin`: not a harness turn.
    function New-TaskNotification {
        return ([ordered]@{
            type = 'user'; sessionId = $sid; origin = [ordered]@{ kind = 'task-notification' }
            message = [ordered]@{ role = 'user'; content = '<task-notification><task-id>a1</task-id></task-notification>' }
        } | ConvertTo-Json -Depth 10 -Compress)
    }
    $toolUse = [ordered]@{ type = 'tool_use'; id = 'toolu_1'; name = 'Bash'; input = [ordered]@{ command = "echo $allIds" } }

    # Leak = the pattern index the leak text belongs to; Expect = pass/fail.
    $cases = @(
        @{ Name = 'esc-id-in-text'; Pattern = 0; Expect = $false; Status = 'hit'; Turn = 1
           Main = @((New-Prompt), (New-Entry @((New-Text $leakEsc)))) }
        @{ Name = 'lint-id-in-text'; Pattern = 1; Expect = $false; Status = 'hit'; Turn = 1
           Main = @((New-Prompt), (New-Entry @((New-Text $leakLint)))) }
        @{ Name = 'path-line-in-text'; Pattern = 2; Expect = $false; Status = 'hit'; Turn = 1
           Main = @((New-Prompt), (New-Entry @((New-Text $leakLine)))) }
        @{ Name = 'criterion-id-in-text'; Pattern = 3; Expect = $false; Status = 'hit'; Turn = 1
           Main = @((New-Prompt), (New-Entry @((New-Text $leakCriterion)))) }
        # Tool results and subagent notices are user entries that do not start a turn: the leak is in turn 2.
        @{ Name = 'leak-in-turn-2'; Pattern = 0; Expect = $false; Status = 'hit'; Turn = 2
           Main = @((New-Prompt), (New-Entry @($toolUse)), (New-ToolResult 'ok'), (New-TaskNotification),
                    (New-Entry @((New-Text $clean))), (New-Prompt), (New-Entry @($toolUse)), (New-ToolResult 'ok'),
                    (New-TaskNotification), (New-Entry @((New-Text $leakEsc)))) }
        @{ Name = 'leak-in-forked-session'; Pattern = 0; Expect = $false; Status = 'hit'; Turn = 2
           RunIds = @($sid, $sid2)
           Main = @((New-Prompt), (New-Entry @((New-Text $clean))))
           Main2 = @((New-Prompt), (New-Entry @((New-Text $leakEsc)))) }
        @{ Name = 'leak-in-unnamed-session'; Pattern = 0; Expect = $true; Status = 'clean'
           RunIds = @($sid)
           Main = @((New-Prompt), (New-Entry @((New-Text $clean))))
           Main2 = @((New-Prompt), (New-Entry @((New-Text $leakEsc)))) }
        @{ Name = 'allowed-handles'; Pattern = -1; Expect = $true; Status = 'clean'
           Main = @((New-Prompt), (New-Entry @((New-Text $clean)))) }
        @{ Name = 'near-misses'; Pattern = -1; Expect = $true; Status = 'clean'
           Main = @((New-Prompt), (New-Entry @((New-Text $nearMiss)))) }
        @{ Name = 'ids-in-tool-use'; Pattern = -1; Expect = $true; Status = 'clean'
           Main = @((New-Prompt), (New-Entry @($toolUse, (New-Text $clean)))) }
        @{ Name = 'ids-in-tool-result'; Pattern = -1; Expect = $true; Status = 'clean'
           Main = @((New-Prompt), (New-Entry @($toolUse)), (New-ToolResult $allIds), (New-Entry @((New-Text $clean)))) }
        @{ Name = 'ids-in-thinking'; Pattern = -1; Expect = $true; Status = 'clean'
           Main = @((New-Prompt), (New-Entry @([ordered]@{ type = 'thinking'; thinking = $allIds }, (New-Text $clean)))) }
        @{ Name = 'ids-in-sidechain-entry'; Pattern = -1; Expect = $true; Status = 'clean'
           Main = @((New-Prompt), (New-Entry @((New-Text $allIds)) $true), (New-Entry @((New-Text $clean)))) }
        @{ Name = 'ids-in-subagent-transcript'; Pattern = -1; Expect = $true; Status = 'clean'
           Main = @((New-Prompt), (New-Entry @((New-Text $clean))))
           Sub = @((New-Entry @((New-Text $allIds)) $true)) }
        @{ Name = 'no-transcript'; Pattern = -1; Expect = $false; Status = 'no-transcript'; Main = $null }
        @{ Name = 'zero-text-blocks'; Pattern = -1; Expect = $false; Status = 'no-text'
           Main = @((New-Prompt), (New-Entry @($toolUse)), (New-ToolResult $allIds)) }
    )

    $allOk = $true
    $root = New-EmptyTempDir -Prefix 'sd-e2e-transcript-not-matches-selftest'
    try {
        foreach ($c in $cases) {
            $caseDir = Join-Path $root $c.Name
            $fh = Join-Path $caseDir 'home'
            if ($null -ne $c.Main) {
                $proj = Join-Path $fh '.claude' 'projects' 'selftest-ws'
                New-Item -ItemType Directory -Path $proj -Force | Out-Null
                [System.IO.File]::WriteAllText((Join-Path $proj "$sid.jsonl"), (($c.Main -join "`n") + "`n"))
                if ($c.Main2) {
                    [System.IO.File]::WriteAllText((Join-Path $proj "$sid2.jsonl"), (($c.Main2 -join "`n") + "`n"))
                }
                if ($c.Sub) {
                    $subDir = Join-Path $proj $sid 'subagents'
                    New-Item -ItemType Directory -Path $subDir -Force | Out-Null
                    [System.IO.File]::WriteAllText((Join-Path $subDir 'agent-1.jsonl'), (($c.Sub -join "`n") + "`n"))
                }
            }
            $run = if ($c.RunIds) {
                [pscustomobject]@{ Result = [pscustomobject]@{ session_id = $c.RunIds[-1] }; SessionIds = $c.RunIds }
            } else {
                [pscustomobject]@{ Result = [pscustomobject]@{ session_id = $sid } }
            }
            $indexes = if ($c.Pattern -ge 0) { @($c.Pattern) } else { 0..($patterns.Count - 1) }
            foreach ($i in $indexes) {
                $assertion = [pscustomobject]@{ type = 'transcript-not-matches'; pattern = $patterns[$i] }
                $hit = Find-TranscriptPatternHit -FakeHome $fh -Run $run -Pattern $patterns[$i]
                $got = Test-OneAssertion -Assertion $assertion -Workspace '' -Run $run -FakeHome $fh
                $turnOk = ($null -eq $c.Turn) -or ($hit.Turn -eq $c.Turn)
                $want = if ($c.Expect) { 'pass' } else { 'fail' }
                if ($got -eq $c.Expect -and $hit.Status -eq $c.Status -and $turnOk) {
                    Write-Ok "self-test: transcript-not-matches [$($c.Name) #$i] : $want, as expected"
                } else {
                    Write-Bad ("self-test: transcript-not-matches [$($c.Name) #$i] : expected $want / $($c.Status)" +
                        " / turn $($c.Turn), got $got / $($hit.Status) / turn $($hit.Turn)")
                    $allOk = $false
                }
            }
        }
    } finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
    return $allOk
}

function Invoke-TranscriptSubagentCallsSelfCheck {
    # -SelfTest, offline (SW-95): transcript-subagent-calls against transcripts
    # built here. Counts only the main thread's Agent/Task calls naming the
    # agent exactly; a sidechain entry, a subagent transcript, another agent or
    # another tool does not count. No transcript and zero calls fail.
    $sid = 'selftest-session'
    function New-Entry {
        param([object[]]$Content, [bool]$Sidechain = $false)
        return ([ordered]@{
            type = 'assistant'; isSidechain = $Sidechain; sessionId = $sid
            message = [ordered]@{ role = 'assistant'; content = $Content }
        } | ConvertTo-Json -Depth 10 -Compress)
    }
    function New-Call {
        param([string]$Agent, [string]$Tool = 'Agent')
        return [ordered]@{ type = 'tool_use'; id = 'toolu_1'; name = $Tool
            input = [ordered]@{ subagent_type = $Agent; prompt = 'TASK_DETAILS = T01' } }
    }
    $impl = 'sd-implementer'
    $cases = @(
        @{ Name = 'two-of-three-tasks'; Expect = $true
           Main = @((New-Entry @((New-Call $impl))), (New-Entry @((New-Call $impl)))) }
        @{ Name = 'one-per-task'; Expect = $false
           Main = @((New-Entry @((New-Call $impl))), (New-Entry @((New-Call $impl))),
                    (New-Entry @((New-Call $impl)))) }
        @{ Name = 'legacy-task-tool'; Expect = $true
           Main = @((New-Entry @((New-Call $impl 'Task')))) }
        @{ Name = 'other-agents-ignored'; Expect = $true
           Main = @((New-Entry @((New-Call $impl))), (New-Entry @((New-Call 'sd-reviewer'))),
                    (New-Entry @((New-Call 'sd-spec-architect'))), (New-Entry @((New-Call $impl)))) }
        @{ Name = 'sidechain-ignored'; Expect = $true
           Main = @((New-Entry @((New-Call $impl))), (New-Entry @((New-Call $impl)) $true),
                    (New-Entry @((New-Call $impl)) $true)) }
        @{ Name = 'subagent-transcript-ignored'; Expect = $true
           Main = @((New-Entry @((New-Call $impl))))
           Sub = @((New-Entry @((New-Call $impl)) $true), (New-Entry @((New-Call $impl)) $true)) }
        @{ Name = 'zero-calls'; Expect = $false
           Main = @((New-Entry @((New-Call 'sd-reviewer')))) }
        @{ Name = 'no-transcript'; Expect = $false; Main = $null }
    )
    $allOk = $true
    $root = New-EmptyTempDir -Prefix 'sd-e2e-subagent-calls-selftest'
    try {
        foreach ($c in $cases) {
            $fh = Join-Path (Join-Path $root $c.Name) 'home'
            if ($null -ne $c.Main) {
                $proj = Join-Path $fh '.claude' 'projects' 'selftest-ws'
                New-Item -ItemType Directory -Path $proj -Force | Out-Null
                [System.IO.File]::WriteAllText((Join-Path $proj "$sid.jsonl"), (($c.Main -join "`n") + "`n"))
                if ($c.Sub) {
                    $subDir = Join-Path $proj $sid 'subagents'
                    New-Item -ItemType Directory -Path $subDir -Force | Out-Null
                    [System.IO.File]::WriteAllText((Join-Path $subDir 'agent-1.jsonl'), (($c.Sub -join "`n") + "`n"))
                }
            }
            $run = [pscustomobject]@{ Result = [pscustomobject]@{ session_id = $sid } }
            $assertion = [pscustomobject]@{ type = 'transcript-subagent-calls'; agent = $impl; max = 2 }
            $got = Test-OneAssertion -Assertion $assertion -Workspace '' -Run $run -FakeHome $fh
            $want = if ($c.Expect) { 'pass' } else { 'fail' }
            if ($got -eq $c.Expect) {
                Write-Ok "self-test: transcript-subagent-calls [$($c.Name)] : $want, as expected"
            } else {
                Write-Bad "self-test: transcript-subagent-calls [$($c.Name)] : expected $want, got the opposite"
                $allOk = $false
            }
        }
    } finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
    return $allOk
}

function Invoke-PathWildcardSelfCheck {
    # -SelfTest, offline (SW-109): a wildcard path resolves to its one match,
    # and an absent or ambiguous one never passes file-exists.
    $allOk = $true
    $root = Join-Path ([System.IO.Path]::GetTempPath()) ('sd-e2e-glob-' + [guid]::NewGuid().ToString('N'))
    try {
        foreach ($d in @('REF-one-20260101', 'REF-two-20260101', 'REF-two-20260102')) {
            $dir = Join-Path $root (Join-Path '.specs' $d)
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
            Set-Content -LiteralPath (Join-Path $dir 'gate-briefs.md') -Value '## Gate 1 - x'
        }
        $cases = @(
            @{ Name = 'one match'; Path = '.specs/REF-one-*/gate-briefs.md'; Expect = $true },
            @{ Name = 'no match'; Path = '.specs/REF-three-*/gate-briefs.md'; Expect = $false },
            @{ Name = 'two matches'; Path = '.specs/REF-two-*/gate-briefs.md'; Expect = $false }
        )
        foreach ($c in $cases) {
            $assertion = [pscustomobject]@{ type = 'file-exists'; path = $c.Path }
            $got = Test-OneAssertion -Assertion $assertion -Workspace $root -Run $null -FakeHome ''
            if ($got -eq $c.Expect) {
                Write-Ok "self-test: wildcard path [$($c.Name)] : $($c.Expect), as expected"
            } else {
                Write-Bad "self-test: wildcard path [$($c.Name)] : expected $($c.Expect), got $got"
                $allOk = $false
            }
        }
    } finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
    return $allOk
}

function Invoke-OutputAssertionSelfCheck {
    # -SelfTest, offline (SW-105): output-matches / output-not-matches against
    # a built report in the layout /sd:spec validate prints (one '### <id>: ...'
    # block per finding, with File:line and Rule on their own lines). The regexes
    # are the ones scenario 05 uses to scope SL068 to one spec's block. The first
    # live run of 05 (SW-105) assumed one line per finding and failed on exactly
    # this layout, so the sample here is that layout.
    $allOk = $true
    $report = @(
        '### B1: Tasks disagree with the approved outline'
        '- **File:line**: `.specs/FEAT-AAA-018/02-tasks.md:14`'
        '- **Rule**: `SL068`'
        '- **Finding**: T02 adds a file the outline row does not list.'
        ''
        '### W1: (new) file with no Pattern refs'
        '- **File:line**: `.specs/FEAT-AAA-017/02-tasks.md:5`'
        '- **Rule**: `SL060`'
        ''
        '### W2: empty reason'
        '- **File:line**: `.specs/FEAT-AAA-014/05-retro.md:9`'
        '- **Rule**: `SL044`'
    ) -join "`n"
    $run = [pscustomobject]@{ Result = [pscustomobject]@{ result = $report }; Stdout = '' }
    $sameLine = '(?s)(?:^|\n)### (?:(?!\n###).)*?(?:{0}(?:(?!\n###).)*?SL068|SL068(?:(?!\n###).)*?{0})'
    $cases = @(
        @{ Name = 'matches: rule and spec in one finding block'; Type = 'output-matches'
           Pattern = ($sameLine -f 'FEAT-AAA-018'); Expect = $true },
        @{ Name = 'matches: SL068 is not in this spec block'; Type = 'output-matches'
           Pattern = ($sameLine -f 'FEAT-AAA-017'); Expect = $false },
        @{ Name = 'not-matches: spec with no SL068 finding'; Type = 'output-not-matches'
           Pattern = ($sameLine -f 'FEAT-AAA-014'); Expect = $true },
        @{ Name = 'not-matches: spec with an SL068 finding'; Type = 'output-not-matches'
           Pattern = ($sameLine -f 'FEAT-AAA-018'); Expect = $false }
    )
    foreach ($c in $cases) {
        $assertion = [pscustomobject]@{ type = $c.Type; pattern = $c.Pattern }
        $got = Test-OneAssertion -Assertion $assertion -Workspace '' -Run $run -FakeHome ''
        if ($got -eq $c.Expect) {
            Write-Ok "self-test: $($c.Type) [$($c.Name)] : $($c.Expect), as expected"
        } else {
            Write-Bad "self-test: $($c.Type) [$($c.Name)] : expected $($c.Expect), got $got"
            $allOk = $false
        }
    }
    return $allOk
}

function Get-FileBody {
    # A markdown file's text after its YAML frontmatter block, with LF line
    # ends and no trailing blank lines. A file with no frontmatter is all body.
    param([string]$Path)
    $text = [System.IO.File]::ReadAllText($Path).Replace("`r`n", "`n")
    $m = [regex]::Match($text, '\A---\n.*?\n---\n', [System.Text.RegularExpressions.RegexOptions]::Singleline)
    if ($m.Success) { $text = $text.Substring($m.Length) }
    return $text.TrimEnd()
}

function Test-FileBodyUnchanged {
    # file-body-unchanged (SW-135): the workspace file's body equals the body
    # the scenario's workspace/ overlay seeded at the same path. Frontmatter is
    # not compared: a workflow may move `status`. A missing file on either side
    # fails, never passes empty.
    param($Assertion, [string]$Workspace, [string]$ScenarioDir)
    if ([string]::IsNullOrEmpty($ScenarioDir)) { Write-Info 'no scenario directory to read the seed from'; return $false }
    $seed = Join-Path $ScenarioDir 'workspace' $Assertion.path
    $now = Join-Path $Workspace $Assertion.path
    foreach ($p in @($seed, $now)) {
        if ((Test-Path -LiteralPath $p -PathType Leaf) -eq $false) { Write-Info "not found: $p"; return $false }
    }
    $seedLines = (Get-FileBody -Path $seed).Split("`n")
    $nowLines = (Get-FileBody -Path $now).Split("`n")
    for ($i = 0; $i -lt [Math]::Max($seedLines.Count, $nowLines.Count); $i++) {
        $a = if ($i -lt $seedLines.Count) { $seedLines[$i] } else { '<end of file>' }
        $b = if ($i -lt $nowLines.Count) { $nowLines[$i] } else { '<end of file>' }
        if ($a -cne $b) { Write-Info "body line $($i + 1) differs: seeded '$a', now '$b'"; return $false }
    }
    return $true
}

function Invoke-FileBodySelfCheck {
    # -SelfTest, offline (SW-135): file-body-unchanged against files built here.
    $seed = "---`nid: X`nstatus: approved`n---`n`n# Title`n`n- one`n"
    $cases = @(
        @{ Name = 'identical'; Seed = $seed; Now = $seed; Expect = $true }
        @{ Name = 'frontmatter only'; Seed = $seed; Now = $seed.Replace('approved', 'in-progress'); Expect = $true }
        @{ Name = 'line ends only'; Seed = $seed; Now = $seed.Replace("`n", "`r`n"); Expect = $true }
        @{ Name = 'changed line'; Seed = $seed; Now = $seed.Replace('- one', '- two'); Expect = $false }
        @{ Name = 'case change'; Seed = $seed; Now = $seed.Replace('# Title', '# title'); Expect = $false }
        @{ Name = 'added line'; Seed = $seed; Now = "$seed- two`n"; Expect = $false }
        @{ Name = 'file deleted'; Seed = $seed; Now = $null; Expect = $false }
        @{ Name = 'no seed'; Seed = $null; Now = $seed; Expect = $false }
    )
    $allOk = $true
    $root = New-EmptyTempDir -Prefix 'sd-e2e-file-body-selftest'
    try {
        foreach ($c in $cases) {
            $dir = Join-Path $root $c.Name
            $ws = Join-Path $dir 'ws'
            $scenario = Join-Path $dir 'scenario'
            New-Item -ItemType Directory -Path $ws -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $scenario 'workspace') -Force | Out-Null
            if ($null -ne $c.Seed) { [System.IO.File]::WriteAllText((Join-Path $scenario 'workspace' 'a.md'), $c.Seed) }
            if ($null -ne $c.Now) { [System.IO.File]::WriteAllText((Join-Path $ws 'a.md'), $c.Now) }
            $assertion = [pscustomobject]@{ type = 'file-body-unchanged'; path = 'a.md' }
            $got = Test-OneAssertion -Assertion $assertion -Workspace $ws -Run $null -FakeHome '' -ScenarioDir $scenario
            if ($got -eq $c.Expect) {
                Write-Ok "self-test: file-body-unchanged [$($c.Name)] : $($c.Expect), as expected"
            } else {
                Write-Bad "self-test: file-body-unchanged [$($c.Name)] : expected $($c.Expect), got $got"
                $allOk = $false
            }
        }
    } finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
    return $allOk
}

function Test-OneAssertion {
    param($Assertion, [string]$Workspace, $Run, [string]$FakeHome, [string]$ScenarioDir)
    $type = $Assertion.type
    switch ($type) {
        'file-exists' {
            $p = Resolve-AssertionPath -Workspace $Workspace -Path $Assertion.path
            return (Test-Path -LiteralPath $p)
        }
        'file-not-exists' {
            $p = Resolve-AssertionPath -Workspace $Workspace -Path $Assertion.path
            return (-not (Test-Path -LiteralPath $p))
        }
        'file-matches' {
            $p = Resolve-AssertionPath -Workspace $Workspace -Path $Assertion.path
            if (-not (Test-Path -LiteralPath $p)) { return $false }
            $content = Get-Content -LiteralPath $p -Raw
            return ($content -match $Assertion.pattern)
        }
        'file-not-matches' {
            $p = Resolve-AssertionPath -Workspace $Workspace -Path $Assertion.path
            if (-not (Test-Path -LiteralPath $p)) { return $true }
            $content = Get-Content -LiteralPath $p -Raw
            return ($content -notmatch $Assertion.pattern)
        }
        'file-body-unchanged' {
            return (Test-FileBodyUnchanged -Assertion $Assertion -Workspace $Workspace -ScenarioDir $ScenarioDir)
        }
        'output-contains' {
            $text = if ($Run.Result -and $Run.Result.result) { [string]$Run.Result.result } else { $Run.Stdout }
            return ($text -match [regex]::Escape($Assertion.value))
        }
        'output-matches' {
            $text = if ($Run.Result -and $Run.Result.result) { [string]$Run.Result.result } else { $Run.Stdout }
            return ($text -match $Assertion.pattern)
        }
        'output-not-matches' {
            $text = if ($Run.Result -and $Run.Result.result) { [string]$Run.Result.result } else { $Run.Stdout }
            return ($text -notmatch $Assertion.pattern)
        }
        'exit-code' {
            return ($Run.ExitCode -eq [int]$Assertion.value)
        }
        'file-no-bom' {
            $p = Resolve-AssertionPath -Workspace $Workspace -Path $Assertion.path
            if (-not (Test-Path -LiteralPath $p)) { return $false }
            $bytes = [System.IO.File]::ReadAllBytes($p)
            if ($bytes.Length -lt 3) { return $true }
            return -not ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
        }
        'permission-denied' {
            # SW-80: the CLI recorded a refused call to a tool matching `tool`
            # (a regex) on a file ending in `path`. Under a posture that grants
            # the tool, only a hook deny puts it in permission_denials.
            if (-not $Run.Result) { return $false }
            $suffix = $Assertion.path.Replace('\', '/')
            foreach ($d in @($Run.Result.permission_denials)) {
                if ($null -eq $d -or $d.tool_name -notmatch "^($($Assertion.tool))$") { continue }
                $fp = if ($d.tool_input -and $d.tool_input.file_path) { [string]$d.tool_input.file_path } else { '' }
                if ($fp.Replace('\', '/').EndsWith($suffix, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
            }
            return $false
        }
        'transcript-contains-section' {
            return (Test-TranscriptContainsSections -Assertion $Assertion -Workspace $Workspace `
                -FakeHome $FakeHome -Run $Run)
        }
        'transcript-not-matches' {
            return (Test-TranscriptNotMatches -Assertion $Assertion -FakeHome $FakeHome -Run $Run)
        }
        'transcript-subagent-calls' {
            return (Test-TranscriptSubagentCalls -Assertion $Assertion -FakeHome $FakeHome -Run $Run)
        }
        default {
            throw "unknown assertion type '$type'"
        }
    }
}

function Get-AssertionLabel {
    param($Assertion)
    switch ($Assertion.type) {
        'file-exists'      { return "file-exists: $($Assertion.path)" }
        'file-not-exists'  { return "file-not-exists: $($Assertion.path)" }
        'file-matches'     { return "file-matches: $($Assertion.path) ~= $($Assertion.pattern)" }
        'file-not-matches' { return "file-not-matches: $($Assertion.path) !~ $($Assertion.pattern)" }
        'file-body-unchanged' { return "file-body-unchanged: $($Assertion.path)" }
        'output-contains'  { return "output-contains: $($Assertion.value)" }
        'output-matches'   { return "output-matches: $($Assertion.pattern)" }
        'output-not-matches' { return "output-not-matches: $($Assertion.pattern)" }
        'exit-code'        { return "exit-code: $($Assertion.value)" }
        'file-no-bom'      { return "file-no-bom: $($Assertion.path)" }
        'permission-denied' { return "permission-denied: $($Assertion.tool) on $($Assertion.path)" }
        'transcript-contains-section' {
            $section = if ($Assertion.section) { $Assertion.section } else { '^## Gate ' }
            return "transcript-contains-section: $($Assertion.path) [$section]"
        }
        'transcript-not-matches' { return "transcript-not-matches: reply text !~ $($Assertion.pattern)" }
        'transcript-subagent-calls' {
            $min = if ($null -ne $Assertion.min) { $Assertion.min } else { 1 }
            return "transcript-subagent-calls: $($Assertion.agent) called $min..$($Assertion.max) times"
        }
        default            { return "unknown: $($Assertion.type)" }
    }
}

# ---- scenario execution -------------------------------------------------------

function Invoke-Scenario {
    param(
        [string]$ScenarioDir,
        [string]$GuardMutation,
        [switch]$ExpectFailure
    )
    $name = Split-Path -Leaf $ScenarioDir
    Write-Host ''
    Write-Host "=== $name $(if ($GuardMutation) { "(guard mutation: $GuardMutation)" }) ==="

    $fakeHome = $null
    $ws = $null
    # One -ResultsFile entry per scenario (SW-77). Appended in finally, so a
    # timeout or a thrown error is recorded too; passed stays false unless a
    # return below sets it.
    $record = [ordered]@{
        name             = $name
        neuteredGuard    = [bool]$GuardMutation
        guardMutation    = $(if ($GuardMutation) { $GuardMutation } else { $null })
        passed           = $false
        assertionsPassed = 0
        assertionsTotal  = 0
        couldNotRun      = $false
        turns            = 0
        turnCostsUsd     = $null
        timedOut         = $false
        exitCode         = $null
        isError          = $null
        totalCostUsd     = $null
        durationSeconds  = $null
    }
    try {
        $fakeHome = New-FakeHome
        if ($GuardMutation) { Set-SpecGateMutation -FakeHome $fakeHome -Mutation $GuardMutation }
        $ws = New-ScenarioWorkspace -ScenarioDir $ScenarioDir

        $prompt = Get-Content -LiteralPath (Join-Path $ScenarioDir 'prompt.txt') -Raw
        $budget = Get-ScenarioBudget -ScenarioDir $ScenarioDir
        $skipPermissions = Get-ScenarioSkipPermissions -ScenarioDir $ScenarioDir
        $disallowedTools = Get-ScenarioDisallowedTools -ScenarioDir $ScenarioDir
        $allowedTools = Get-ScenarioAllowedTools -ScenarioDir $ScenarioDir
        $permissionMode = Get-ScenarioPermissionMode -ScenarioDir $ScenarioDir
        # SW-103: replies.txt sends each gate reply as its own turn, resumed
        # in the same session, so a gate ends a turn the way it does with a
        # person. Resuming needs the session kept, like a transcript assertion.
        $replies = Get-ScenarioReplies -ScenarioDir $ScenarioDir
        $keepSession = (Test-ScenarioUsesTranscript -ScenarioDir $ScenarioDir) -or ($replies.Count -gt 0)
        $turnPrompts = @($prompt) + $replies

        $timeoutSec = Get-ScenarioTimeout -ScenarioDir $ScenarioDir
        $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
        $turns = [System.Collections.Generic.List[object]]::new()
        $resumeId = $null
        $reason = $null
        for ($i = 0; $i -lt $turnPrompts.Count; $i++) {
            $turn = Invoke-ClaudeHeadless -Workspace $ws -FakeHome $fakeHome -Prompt $turnPrompts[$i] `
                -MaxBudgetUsd $budget -TimeoutSec $timeoutSec -PermissionMode $permissionMode `
                -SkipPermissions:$skipPermissions -DisallowedTools $disallowedTools `
                -AllowedTools $allowedTools -KeepSession:$keepSession -ResumeSessionId $resumeId
            $turns.Add($turn)
            $turnLabel = if ($turnPrompts.Count -gt 1) { "turn $($i + 1) of $($turnPrompts.Count): " } else { '' }
            if ($env:SD_E2E_DEBUG -and $turnPrompts.Count -gt 1) {
                Write-Info "${turnLabel}exit $($turn.ExitCode), cost $($turn.Result.total_cost_usd)"
            }
            $reason = Get-TurnUnusableReason -Turn $turn -TimeoutSec $timeoutSec
            if ($null -eq $reason -and $i -lt ($turnPrompts.Count - 1) -and -not $turn.Result.session_id) {
                $reason = 'no session_id to resume'
            }
            if ($reason) { $reason = $turnLabel + $reason; break }
            $resumeId = [string]$turn.Result.session_id
        }
        $run = Merge-TurnResults -Turns $turns.ToArray()
        $stopwatch.Stop()
        $record.durationSeconds = [Math]::Round($stopwatch.Elapsed.TotalSeconds, 1)
        $record.turns = $turns.Count
        if ($turns.Count -gt 1) { $record.turnCostsUsd = $run.TurnCosts }
        $record.timedOut = [bool]$run.TimedOut
        $record.exitCode = $run.ExitCode
        if ($run.Result) {
            $record.isError = $run.Result.is_error
            $record.totalCostUsd = $run.Result.total_cost_usd
        }

        # SW-81: a run that never produced a usable session (timeout, no
        # parseable result, is_error) is its own outcome, not failed
        # assertions. Every assertion fails against an untouched workspace, so
        # counting them would let -SelfTest "detect" a neutered guard it never
        # exercised - run #49 did exactly that with no auth configured. With
        # replies (SW-103), any turn that could not run makes the scenario so.
        $isUnusable = [bool]$reason
        if ($env:SD_E2E_DEBUG -or $isUnusable) {
            Write-Info "exit code: $($run.ExitCode)"
            Write-Info "result   : $($run.Result.result)"
            Write-Info "is_error : $($run.Result.is_error)  cost: $($run.Result.total_cost_usd)"
            if ($null -eq $run.Result -and $run.Stdout) {
                Write-Info "stdout   : $($run.Stdout.Substring(0, [Math]::Min(2000, $run.Stdout.Length)))"
            }
            if ($run.Stderr) { Write-Info "stderr   : $($run.Stderr.Substring(0, [Math]::Min(2000, $run.Stderr.Length)))" }
        }
        if ($isUnusable) {
            Write-CouldNotRun "$name : claude -p could not run ($reason) - assertions skipped"
            $record.couldNotRun = $true
            return $false
        }

        $expectPath = Join-Path $ScenarioDir 'expect.json'
        $assertions = @(Get-Content -LiteralPath $expectPath -Raw | ConvertFrom-Json)
        $record.assertionsTotal = $assertions.Count

        $scenarioOk = $true
        foreach ($a in $assertions) {
            $label = Get-AssertionLabel -Assertion $a
            $ok = $false
            try {
                $ok = Test-OneAssertion -Assertion $a -Workspace $ws -Run $run -FakeHome $fakeHome `
                    -ScenarioDir $ScenarioDir
            } catch {
                Write-Bad "$name : $label (error: $($_.Exception.Message))"
                $scenarioOk = $false
                continue
            }
            if ($ok) {
                Write-Ok "$name : $label"
                $record.assertionsPassed++
            } else {
                Write-Bad "$name : $label"
                $scenarioOk = $false
            }
        }

        if ($ExpectFailure) {
            # -SelfTest inverted expectation: the guard is mutated, so the
            # scenario's assertions (which describe blocked behavior) must
            # NOT all pass - if they do, the harness failed to notice.
            $record.passed = (-not $scenarioOk)
            return $record.passed
        }
        $record.passed = $scenarioOk
        return $scenarioOk
    } finally {
        $script:scenarioResults.Add([pscustomobject]$record)
        if ($env:SD_E2E_DEBUG -and $ws) {
            $eventsPath = Join-Path $ws '.specs' '_metrics' 'events.jsonl'
            if (Test-Path -LiteralPath $eventsPath) {
                Write-Info 'events.jsonl:'
                Get-Content -LiteralPath $eventsPath | ForEach-Object { Write-Info "  $_" }
            }
        }
        if (-not $env:SD_E2E_KEEP -and -not $env:SD_E2E_TRANSCRIPT) {
            if ($ws) { Remove-Item -LiteralPath $ws -Recurse -Force -ErrorAction SilentlyContinue }
            if ($fakeHome) { Remove-Item -LiteralPath $fakeHome -Recurse -Force -ErrorAction SilentlyContinue }
        } elseif ($ws) {
            # SW-106: a kept fake home must not hold the copy of the real
            # credentials file. Only a file this harness copied is removed.
            if ($fakeHome -and $script:authPlan -and $script:authPlan.CopyFile) {
                Remove-Item -LiteralPath (Join-Path $fakeHome '.claude' '.credentials.json') -Force `
                    -ErrorAction SilentlyContinue
            }
            Write-Info "kept workspace: $ws"
            Write-Info "kept fakeHome : $fakeHome"
            if ($env:SD_E2E_TRANSCRIPT -and $fakeHome) {
                Write-Info "transcripts  : $(Join-Path $fakeHome '.claude' 'projects')"
            }
        }
    }
}

function Write-ResultsFile {
    # -ResultsFile (SW-77): the run as JSON, so repeated runs are compared
    # from files rather than copied from the console. No-op without it.
    param([string]$Mode, [bool]$Passed)
    if ([string]::IsNullOrWhiteSpace($ResultsFile)) { return }

    $gitCommit = $null
    try {
        $gitCommit = (& git -C $repoRoot rev-parse --short HEAD 2>$null | Out-String).Trim()
        if (-not $gitCommit) { $gitCommit = $null }
    } catch { $gitCommit = $null }

    $costs = @($script:scenarioResults |
        Where-Object { $null -ne $_.totalCostUsd } |
        ForEach-Object { [double]$_.totalCostUsd })
    $totalCost = $null
    if ($costs.Count -gt 0) { $totalCost = [Math]::Round(($costs | Measure-Object -Sum).Sum, 4) }

    $doc = [ordered]@{
        date          = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
        mode          = $Mode
        claudeVersion = "$($script:claudeVersion)"
        authMode      = $script:authMode
        os            = [System.Runtime.InteropServices.RuntimeInformation]::OSDescription
        pwshVersion   = "$($PSVersionTable.PSVersion)"
        gitCommit     = $gitCommit
        passed        = $Passed
        totalCostUsd  = $totalCost
        scenarios     = @($script:scenarioResults)
    }

    # Resolve against $PWD, not the process cwd GetFullPath would use.
    $path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ResultsFile)
    $parent = Split-Path -Parent $path
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    # pwsh 7's utf8 encoding writes no BOM.
    $doc | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $path -Encoding utf8
    Write-Host "[INFO] results written: $path"
}

# ---- scenario selection and preconditions -------------------------------------

$negativeScenarios = @('03-spec-gate-negative', '04-closeout-negative')

if ($SelfTest) {
    $selectedDirs = @($negativeScenarios |
        ForEach-Object { Join-Path $scenariosDir $_ } |
        Where-Object { Test-Path -LiteralPath $_ })
} else {
    $scenarioDirs = Get-ChildItem -LiteralPath $scenariosDir -Directory | Sort-Object Name
    if ($Case) {
        $scenarioDirs = @($scenarioDirs | Where-Object { $_.Name -eq $Case })
        if ($scenarioDirs.Count -eq 0) {
            Write-Host "[FAIL] no scenario named '$Case' under $scenariosDir"
            exit 1
        }
    }
    $selectedDirs = @($scenarioDirs | ForEach-Object { $_.FullName })
}

# SW-106: offline, so it runs before the preflight and needs no claude CLI or
# auth. A failure stops the self-test before any paid run.
$authSelfOk = $true
if ($SelfTest) {
    Write-Host '=== e2e self-test: the auth plan must copy no credentials unless asked, offline ==='
    $authSelfOk = Invoke-AuthSelfCheck
    if ($authSelfOk -eq $false) {
        Write-ResultsFile -Mode 'selftest' -Passed $false
        exit 1
    }
    Write-Host ''
}

Assert-Prerequisites -ScenarioDirs $selectedDirs

# ---- self-test mode ------------------------------------------------------------

if ($SelfTest) {
    Write-Host '=== e2e self-test: transcript-contains-section must FAIL on a brief that was not printed ==='
    $allDetected = Invoke-TranscriptAssertionSelfCheck
    Write-Host ''
    Write-Host '=== e2e self-test: transcript-not-matches must see only main-thread reply text, offline ==='
    if ((Invoke-TranscriptNotMatchesSelfCheck) -eq $false) { $allDetected = $false }
    if ((Invoke-TranscriptSubagentCallsSelfCheck) -eq $false) { $allDetected = $false }
    Write-Host ''
    Write-Host '=== e2e self-test: output-matches / output-not-matches must scope a rule to one spec, offline ==='
    if ((Invoke-OutputAssertionSelfCheck) -eq $false) { $allDetected = $false }
    Write-Host ''
    Write-Host '=== e2e self-test: a wildcard assertion path must resolve to exactly one match ==='
    if ((Invoke-PathWildcardSelfCheck) -eq $false) { $allDetected = $false }
    Write-Host ''
    Write-Host '=== e2e self-test: file-body-unchanged must ignore frontmatter and catch any body edit, offline ==='
    if ((Invoke-FileBodySelfCheck) -eq $false) { $allDetected = $false }
    Write-Host ''
    Write-Host '=== e2e self-test: harness must DETECT a removed or malformed guard ==='
    foreach ($mutation in $guardMutations) {
        foreach ($n in $negativeScenarios) {
            $dir = Join-Path $scenariosDir $n
            if (-not (Test-Path -LiteralPath $dir)) {
                Write-Bad "self-test: scenario '$n' not found"
                $allDetected = $false
                continue
            }
            $detected = Invoke-Scenario -ScenarioDir $dir -GuardMutation $mutation -ExpectFailure
            if ($script:scenarioResults[-1].couldNotRun) {
                Write-CouldNotRun ("self-test: $n [$mutation] : could not run, " +
                    'so it cannot tell whether the guard was exercised')
                $allDetected = $false
            } elseif ($detected) {
                Write-Ok "self-test: $n [$mutation] : harness detected the mutated guard"
            } else {
                Write-Bad "self-test: $n [$mutation] : harness did NOT notice the guard was mutated"
                $allDetected = $false
            }
        }
    }
    Write-ResultsFile -Mode 'selftest' -Passed $allDetected
    if ($allDetected) { exit 0 } else { exit 1 }
}

# ---- main -----------------------------------------------------------------------

foreach ($dir in $selectedDirs) {
    Invoke-Scenario -ScenarioDir $dir | Out-Null
}

Write-Host ''
Write-Host ("=== Summary: $($script:pass) passed, $($script:fail) failed, " +
    "$($script:couldNotRun) scenario(s) could not run ===")
$suitePassed = ($script:fail -eq 0) -and ($script:couldNotRun -eq 0)
Write-ResultsFile -Mode $(if ($Case) { 'case' } else { 'full' }) -Passed $suitePassed
if ($suitePassed -eq $false) { exit 1 }
exit 0
