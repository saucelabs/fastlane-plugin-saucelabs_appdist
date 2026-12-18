# Changelog

## 3.0.0

Uploads go through the App Distribution API v3 (`POST /api/v3/builds/upload`). `api_version: :legacy` keeps the 2.x upload, unchanged, for servers still running legacy TestFairy.

### Added

- `api_version` defaults to `:v3`; the API key is sent as the `X-API-Key` header.
- `release_notes`, `folder` and `build_groups`, the API v3 names for `comment`, `folder_name` and `testers_groups`.
- The action returns the upload response, the same hash it sets in `lane_context`.
- With `:v3` the response keeps the 2.x top-level keys, rebuilt from the API v3 `build`, next to the API v3 response.

### Changed

- `team_id` is required with `:v3`; the lane fails before uploading without it.
- The 2.x names `comment`, `folder_name`, `testers_groups` and `community_token` print a deprecation warning with `:v3`.
- `landing_page_mode` and `auto_update` are sent only when the lane sets them, so a bare upload no longer opens a closed install page.
- `metrics`, `options` and `custom` warn and are not sent with `:v3`; `platform` is sent for `.zip` uploads only and warns for `.ipa`, `.apk` and `.aab`.
- Errors from API v3 raise its code and message, whichever of its error shapes the server sent.

### Deprecated

- The 2.x top-level response keys (`build_id`, `app_url`, `landing_page_url` and the rest). They stay in the `:v3` response for now; the first read of each prints the API v3 field to use instead. See README, Deprecated response keys.

### Upgrading from 2.x

| What | 2.x | 3.0 |
|------|-----|-----|
| Endpoint | `/api/upload`, key in the `api_key` field | `/api/v3/builds/upload`, key in the `X-API-Key` header |
| API key | Your own key, or a key migrated from TestFairy | Your own App Distribution key only: a migrated TestFairy key gets `HTTP 401` (it still works with `api_version: :legacy`) |
| `team_id` | Needed only when a bundle id is on several of your teams | Required on every upload: add it to the lane |
| Parameter names | `comment`, `folder_name`, `testers_groups`, `community_token` | `release_notes`, `folder`, `build_groups`, `landing_page_slug`; the old names warn |
| Tester groups | Granted the build only when `notify` was on | Granted on every upload; `notify` only sends the email |
| Who `notify` emails | Every tester who can install the build | Same |
| Same version and version code, different file | Replaced the existing build | Fails with `code conflict`: bump the version or version code, or turn on Allow duplicate versions for the app (see README, Version numbers) |
| Same file uploaded again | Replaced the build and fired the upload webhook | Returns the existing build; no new upload, no webhook, slug and mode not applied |
| `landing_page_mode` not set | Sent as `open`, opening a closed page | Not sent; the page keeps its mode |
| `auto_update` not set | Sent as `off`, ignored by the server | Not sent; the app keeps its setting |
| `auto_update` set by a member | Ignored | Fails with `code auto_update_forbidden`: only account owners and org admins may set it (see README, Auto-update) |
| Return value | `true`, not the response | The response hash, also in `lane_context` |
| Response | Flat legacy response | The API v3 response plus the 2.x keys rebuilt from it; reading a 2.x key prints a deprecation warning; `app_url` and `icon_url` are `nil` for an app with a slug |
| Errors | `{status, code, message}` | `{error, error_code}`, `{error, message}` or `{error}`; the plugin raises the code and message either way, and the error in `lane_context` also carries `status`, `code` and `message` |
