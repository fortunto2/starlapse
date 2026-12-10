# Starlapse YouTube channel kit

Prepared 2026-12-10 by the autonomous run (run-24h#35). The channel does not exist yet: creating it
needs Rustam's Google login, the only step below that is his.

## Channel

- **Name**: Starlapse
- **Handle**: @starlapseapp (fallback @starlapse-app)
- **Avatar**: `avatar.png` (800x800, the app icon)
- **Banner**: `banner.png` (2560x1440, text inside the 1546x423 safe area)
- **Description**:

  Night-sky time-lapses and star stacks shot on an iPhone with Starlapse. Milky Way, star trails,
  meteors and satellites, from a phone on a tripod, no camera rig. Short tips on settings,
  where to point, and what one dark night gives you.

  Get Starlapse: https://apps.apple.com/app/id6801191027?ct=yt-starlapse
  Site: https://starlapse.app/?utm_source=yt-starlapse&utm_medium=channel

- **Links block**: App Store (link above), starlapse.app (link above).
- **utm_source** for every link from this channel: `yt-starlapse` (add it to superduper-analytics
  `registry/sources.yaml` and a row to youtube-publish `channels.toml` once the channel exists).

## Shorts

1. `site/public/video/starlapse-promo-1.mp4` (24 s, 720x1280, ready).
   Title: `Your iPhone can shoot the Milky Way #shorts`.
   Description: `Starlapse turns an iPhone on a tripod into a night-sky time-lapse camera.
   App: https://apps.apple.com/app/id6801191027?ct=short-promo-1` (no ask in the video,
   per docs/marketing.md: the CTA lives in the pinned comment "what app is this? Starlapse").
2-5. Need real night footage (docs/marketing.md Phase 1: 3-5 shorts per dark night). Formats in
   order: "3 settings for stars on iPhone", POV, one night story, iPhone vs a camera.

## His one step

Create the channel on the Google account that owns the product (studio.youtube.com, name and
handle above), then in video-analyzer: `uv run scripts/yt_upload.py --account starlapse auth`.
After that the run uploads the avatar, banner, description and Short 1 itself.
