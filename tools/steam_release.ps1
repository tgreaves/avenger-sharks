# Export the Steam builds and upload them with SteamPipe. Usually run through the helpers
# next to it, which can be double-clicked:
#
#   steam_build.cmd             Export and check only.
#   steam_preview.cmd           Export, then a SteamPipe dry run (uploads nothing).
#   steam_upload.cmd [branch]   Export, then upload. Asks for a beta branch if none is given.
#
# Add -SkipExport to any of them to reuse the builds already in builds\steam.
#
# Builds come from the last commit, never from uncommitted edits. Settings, including the
# depot IDs, are in steam_release.json. The Steam account name is asked for once and kept in
# steam_user.txt (ignored by git). Passwords are only ever typed into steamcmd, which
# remembers the sign-in.
param(
	[string]$User = "",
	[string]$Branch = "",
	[switch]$Preview,
	[switch]$Upload,
	[switch]$AskBranch,
	[switch]$SkipExport,
	[string]$Config = "$PSScriptRoot\steam_release.json"
)
$ErrorActionPreference = "Stop"

$repo = Split-Path $PSScriptRoot -Parent
$settings = Get-Content $Config -Raw | ConvertFrom-Json
$out = Join-Path $repo "builds\steam"
$work = Join-Path $repo "builds\work"
$platforms = @(
	@{ Name = "windows"; Preset = "Windows Desktop (Steam)"
		Files = "avenger-sharks.exe", "libgodotsteam.windows.template_release.x86_64.dll", "steam_api64.dll" },
	@{ Name = "linux"; Preset = "Linux/X11 Steam"
		Files = "avenger-sharks.x86_64", "libgodotsteam.linux.template_release.x86_64.so", "libsteam_api.so" },
	@{ Name = "macos"; Preset = "macOS (Steam)"
		Files = "avenger-sharks.app\Contents\MacOS\avenger-sharks",
			"avenger-sharks.app\Contents\Frameworks\libgodotsteam.macos.template_release.universal.dylib",
			"avenger-sharks.app\Contents\Frameworks\libsteam_api.dylib" }
)

function Reset-Folder($path) {
	if (Test-Path $path) { Remove-Item $path -Recurse -Force }
	New-Item -ItemType Directory -Force $path | Out-Null
}

# Godot reports some failures only in its log, so check both.
function Invoke-Godot($what, $log, $arguments) {
	$quoted = ($arguments | ForEach-Object { '"' + $_ + '"' }) -join " "
	$process = Start-Process $settings.godot $quoted -NoNewWindow -Wait -PassThru `
		-RedirectStandardOutput $log -RedirectStandardError "$log.err"
	$problems = Select-String -Path $log, "$log.err" -Pattern "SCRIPT ERROR|Parse Error|Compile Error|Project export .* failed|Cannot export"
	if ($process.ExitCode -ne 0 -or $problems) {
		$problems | Select-Object -First 10 | ForEach-Object { Write-Host $_.Line }
		throw "$what failed. Log: $log"
	}
}

# --- Checks that should stop a release before any work is done ---

$user_file = Join-Path $PSScriptRoot "steam_user.txt"
if ($Preview -and $Upload) { throw "Use either -Preview or -Upload, not both." }
$use_steam = $Preview -or $Upload
if ($AskBranch -and -not $Branch) {
	$Branch = "$(Read-Host "Beta branch to set live (leave blank to upload without setting it live)")".Trim()
}
if ($use_steam -and -not $User) {
	if (Test-Path $user_file) { $User = "$(Get-Content $user_file -Raw)".Trim() }
	if (-not $User) {
		$User = "$(Read-Host "Steam account name for uploads (not the password)")".Trim()
		if (-not $User) { throw "A Steam account name is needed." }
		Set-Content $user_file $User
	}
}

if ($Branch -eq "default") { throw "Set the default branch live in Steamworks, not from here." }
if ($Branch -and -not $Upload) { throw "-Branch only makes sense with -Upload." }
if ($use_steam) {
	if (-not (Test-Path $settings.steamcmd)) { throw "steamcmd not found at $($settings.steamcmd)." }
	foreach ($platform in $platforms) {
		if ($settings.depots.($platform.Name) -notmatch "^\d+$") { throw "No $($platform.Name) depot ID in $Config." }
	}
}

$commit = (git -C $repo rev-parse --short HEAD)
$constants = (git -C $repo show HEAD:Scripts/Constants.gd) -join "`n"
$version = [regex]::Match($constants, 'GAME_VERSION = "([^"]+)"').Groups[1].Value
$dev_flags = [regex]::Matches($constants, '(?m)^const (DEV_\w+) = (?!false\b|0\b|"")[^\n]*')
if ($dev_flags.Count) { throw "Dev flags are still on: " + (($dev_flags | ForEach-Object { $_.Groups[1].Value }) -join ", ") }
if (git -C $repo status --porcelain --untracked-files=no) {
	Write-Warning "You have uncommitted changes. They will NOT be in this build."
}
Write-Host "Avenger Sharks $version ($commit)"

# --- Export ---

if (-not $SkipExport) {
	# A clean copy of the commit, so an open Godot editor can't interfere.
	Reset-Folder $work
	$source = Join-Path $work "source"
	git -C $repo archive --format=zip -o "$work\source.zip" HEAD
	if ($LASTEXITCODE) { throw "git archive failed." }
	Expand-Archive "$work\source.zip" $source

	Write-Host "Importing assets..."
	Invoke-Godot "Import" "$work\import.log" @("--headless", "--path", $source, "--import")

	foreach ($platform in $platforms) {
		$name = $platform.Name
		Write-Host "Exporting $name..."
		New-Item -ItemType Directory -Force "$source\builds\steam\$name" | Out-Null
		Invoke-Godot "$name export" "$work\$name.log" @("--headless", "--path", $source, "--export-release", $platform.Preset)
	}

	# Steam needs the .app itself, not the zip.
	Expand-Archive "$source\builds\steam\macos\avenger-sharks.zip" "$source\builds\steam\macos"
}

$built = if ($SkipExport) { $out } else { Join-Path $work "source\builds\steam" }
foreach ($platform in $platforms) {
	foreach ($file in $platform.Files) {
		$path = Join-Path $built "$($platform.Name)\$file"
		if (-not (Test-Path $path) -or (Get-Item $path).Length -eq 0) { throw "Missing from the $($platform.Name) build: $file" }
	}
}

if (-not $SkipExport) {
	# Only replace the previous builds once all three are good.
	foreach ($platform in $platforms) {
		$target = Join-Path $out $platform.Name
		Reset-Folder $target
		Copy-Item "$built\$($platform.Name)\*" $target -Recurse
	}
	Set-Content "$out\version.txt" "$version ($commit)"
	Remove-Item $work -Recurse -Force
}
$description = Get-Content "$out\version.txt"
Write-Host "Builds ready in ${out}: $description"

if (-not $use_steam) { return }

# --- SteamPipe ---

$logs = Join-Path $repo "builds\steampipe"
New-Item -ItemType Directory -Force $logs | Out-Null
$preview_flag = if ($Upload) { "0" } else { "1" }
$depots = foreach ($platform in $platforms) {
@"
		"$($settings.depots.($platform.Name))"
		{
			"ContentRoot" "$out\$($platform.Name)"
			"FileMapping"
			{
				"LocalPath" "*"
				"DepotPath" "."
				"Recursive" "1"
			}
			"FileExclusion" "*.zip"
		}
"@
}
$vdf = @"
"AppBuild"
{
	"AppID" "$($settings.app_id)"
	"Desc" "$description"
	"ContentRoot" "$out"
	"BuildOutput" "$logs"
	"Preview" "$preview_flag"
	"SetLive" "$Branch"
	"Depots"
	{
$($depots -join "`n")
	}
}
"@
$script = Join-Path $logs "app_build.vdf"
[IO.File]::WriteAllText($script, $vdf)

if ($Upload) { Write-Host "Uploading $description..." } else { Write-Host "Preview only, nothing will be uploaded..." }
& $settings.steamcmd +login $User +run_app_build $script +quit
if ($LASTEXITCODE) { throw "steamcmd failed (exit code $LASTEXITCODE). Logs: $logs" }
if (-not $Upload) {
	Write-Host "Preview finished. Nothing was uploaded."
} else {
	$build_id = [regex]::Match((Get-Content "$logs\app_build_$($settings.app_id).log" -Raw), "BuildID (\d+)").Groups[1].Value
	$live = if ($Branch) { "live on '$Branch'" } else { "not live on any branch yet" }
	Write-Host "Uploaded $description as build $build_id, $live."
	Write-Host "https://partner.steamgames.com/apps/builds/$($settings.app_id)"
}
