# Master Discord Custom RPC (iOS 16.6 / TrollFools)

A standalone, zero-dependency Objective-C `.dylib` for iOS Discord, compiled automatically via GitHub Actions and injected directly with **TrollFools**.

## Features Included
- **All Activity Styles:** Playing, Streaming (Twitch/YouTube URL), Listening, Watching, and Competing.
- **Full Rich Presence Fields:**
  - Direct image & animated GIF URLs (`https://...`) auto-resolved via Discord's external-assets proxy (`mp:external/...`), or pre-uploaded Developer Portal asset keys.
  - Clickable URLs on Line 1 (`details_url`), Line 2 (`state_url`), Large Image (`large_url`), and Small Badge (`small_url`).
  - Up to **2 Custom Buttons** (`buttons` + `metadata.button_urls`).
  - **Member-List Display Override** (`status_display_type`: Name, State, or Details).
  - **Online Status Selector** (`Online`, `Idle`, `DND`, `Invisible`) and **Platform Spoofing** (`iOS`, `Desktop`, `PS5`, `Xbox`).
  - **Party Size Counter** (`(2 of 4)`).
- **Persistent Timer & Progress Bars:**
  - Change games, styles, or text anytime without resetting your running elapsed timer.
  - Set custom elapsed hours/minutes, reset to `00:00`, or set a countdown/progress bar duration.
- **Presets, JSON Import/Export & Auto-Rotation:**
  - Save unlimited activity profiles, share/import configs as JSON, and auto-rotate presets on a timer.
- **Dynamic iOS Placeholders:** `{battery}`, `{time}`, `{date}`, `{device}`, `{ios}`.
- **Live Discord-Style Preview Card & Gateway Resume (Op 6):**
  - Real-time dark-mode preview inside the settings sheet, rate-limit protection, and Gateway Session Resuming.

## How to Build & Inject
1. Upload all files in this archive (`CustomRPC.m`, `README.md`, and `.github/workflows/build.yml`) to a **private** GitHub repository.
2. Open the **Actions** tab in GitHub and download the **DiscordCustomRPC-dylib** artifact once the build turns green.
3. Unzip `DiscordCustomRPC-dylib.zip` in the iOS **Files** app to get `DiscordCustomRPC.dylib`.
4. Open **TrollFools** -> tap **Discord** -> tap **Inject** -> select `DiscordCustomRPC.dylib`.
5. Launch Discord, open any server channel once (to auto-capture your token), and **double-tap with 3 fingers** anywhere on screen to open **Master Custom RPC**.
