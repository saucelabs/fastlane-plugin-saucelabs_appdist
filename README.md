# fastlane-plugin-saucelabs_appdist

[![Gem Version](https://badge.fury.io/rb/fastlane-plugin-saucelabs_appdist.svg)](https://rubygems.org/gems/fastlane-plugin-saucelabs_appdist)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

A [Sauce Labs](https://saucelabs.com) fastlane plugin for uploading builds to **Mobile App Distribution**.

For more information about Sauce Labs Mobile App Distribution, see the [product page](https://saucelabs.com/products/mobile-testing/app-betas).

## Installation

```sh
fastlane add_plugin saucelabs_appdist
```

Or add the plugin manually to your project's `Pluginfile`:

```ruby
gem 'fastlane-plugin-saucelabs_appdist'
```

Plugin 2.1.0 and later use Faraday 2 and need fastlane 2.238.0 or newer; the rubyzip path-traversal fix needs fastlane 2.240.0 or newer. An older fastlane keeps resolving plugin 2.0.0. A project already locked on fastlane 2.237 and plugin 2.0.0 stays there silently when only one gem is updated, so update both together:

```sh
bundle update fastlane fastlane-plugin-saucelabs_appdist
```

## Usage

Plugin 3.0 uploads through the App Distribution API v3 (`POST /api/v3/builds/upload`). Point `upload_url` at your App Distribution host and name the team that owns the app:

```ruby
saucelabs_appdist(
  api_key: "your_api_key",
  upload_url: "https://your-org.testfairy.com",
  ipa: "./path/to/app.ipa",
  team_id: 42,
  release_notes: "Build #{lane_context[SharedValues::BUILD_NUMBER]}"
)
```

### Uploading to the same app every time

An upload finds its app by bundle id within the team you name, and by `folder`: an upload finds an existing app only when the folder matches what that app already has, and an upload that sends no folder looks only among apps that have none. Send the same `team_id` and `folder` on every upload, or no folder at all. Changing the folder mid-pipeline routes the next build to a different app.

```ruby
saucelabs_appdist(
  api_key: "your_api_key",
  ipa: "./path/to/app.ipa",
  team_id: 42,
  landing_page_slug: "my-app-beta"
)
```

Every upload then appends a build to the same app, and `/install/my-app-beta` always serves the latest one. Re-sending the same `landing_page_slug` on every upload is safe — an app may keep claiming its own slug.

### Version numbers

An app holds one build per version and version code, read from the uploaded file. What an upload does depends on what is already there:

| Already on the app | Upload | Result |
|--------------------|--------|--------|
| Nothing with this version and version code | Any file | New build |
| A build with the same version and version code | **A different file** | **Fails with `code conflict`**; nothing is uploaded |
| A build with the same version and version code | The exact same file | The existing build is returned; nothing is uploaded again |

Plugin 2.x replaced the existing build in the second case. With 3.0, give every build you upload its own version or version code, for example by bumping the build number in the lane before building:

```ruby
increment_build_number(build_number: ENV["CI_PIPELINE_IID"])   # iOS: CFBundleVersion
# Android: set versionCode from the CI build number in build.gradle
gradle(task: "assemble", build_type: "Release")
saucelabs_appdist(api_key: "...", apk: lane_context[SharedValues::GRADLE_APK_OUTPUT_PATH], team_id: 42)
```

If a pipeline really needs to upload several builds with the same version, turn on **Allow duplicate versions** in the app's settings in App Distribution. Each upload then becomes a new build, named like `1.2 (2)`.

The failure leaves the server's answer in `lane_context`, including the id of the build already holding that version:

```ruby
begin
  saucelabs_appdist(api_key: "...", ipa: "./app.ipa", team_id: 42)
rescue FastlaneCore::Interface::FastlaneError
  error = lane_context[SharedValues::SAUCELABS_APPDIST_UPLOAD_ERROR]
  raise unless error.is_a?(Hash) && error["error"] == "conflict"

  UI.important("Version already uploaded as build #{error['existing_build_id']}: bump the build number")
  raise
end
```

### Auto-update

`auto_update` sets the app's **Auto-update** SDK setting: testers on an older build are prompted to install the newest one when they open the app. It is the same setting as App Settings › SDK Settings › Auto-update in App Distribution.

| Who runs the upload | `auto_update` in the lane | Result |
|---------------------|---------------------------|--------|
| Anyone | Not set | Not sent; the app keeps its setting |
| Account owner or org admin | `on` / `off` | The setting is switched on or off, and the build is uploaded |
| Any other role | `on` / `off` | **Fails with `code auto_update_forbidden`**; nothing is uploaded |
| Anyone | Any other value | Fails with `code invalid_auto_update`; nothing is uploaded |

It only applies when your organization has SDK data enabled, and never to `.zip` uploads; otherwise the field is ignored and the upload goes ahead. Plugin 2.x sent `auto_update: "off"` on every upload and the server ignored it, so a lane that never set it is unaffected. If a lane sets `auto_update` but runs with a member's API key, remove the parameter or use an owner or admin key.

## Parameters

| Key | Description | Default |
|-----|-------------|---------|
| `api_key` | API Key for Sauce Labs App Distribution, sent as the `X-API-Key` header | — |
| `ipa` | Path to your IPA file (iOS) | — |
| `apk` | Path to your APK file (Android) | — |
| `upload_url` | Your App Distribution host | `https://app.testfairy.com` |
| `team_id` | Team that owns the app. **Required** | — |
| `release_notes` | Release notes, added to email notifications. A literal `\n` becomes a line break | `No comment provided` |
| `folder` | Dashboard folder of the app. Keep it the same on every upload | — |
| `tags` | Tags for the build | `[]` |
| `metadata` | Key-value pairs stored on the build, returned under `metadata` | `{}` |
| `build_groups` | Tester groups granted this build. `all` gives every tester of the organization access | `[]` |
| `notify` | Email the build's testers (`on`/`off`/`1`/`0`): everyone who can install the build, not only the groups in `build_groups` | `off` |
| `landing_page_slug` | Custom URL token for the app's install page, served at `/install/<slug>` | — |
| `landing_page_mode` | Install page visibility (`open`/`closed`). Not sent unless set, so the page keeps its mode | — |
| `app_description` | Description on the app's install page. Not sent when blank | — |
| `sync_to_saucelabs` | Also upload the file to Sauce Labs app storage (`on`/`off`) | `off` |
| `auto_update` | The app's Auto-update SDK setting (`on`/`off`). Account owners and org admins only; not sent unless set | — |
| `symbols_file` | dSYM zip or mapping file | — |
| `timeout` | Request timeout in seconds | — |
| `api_version` | `:v3`, or `:legacy` for a server still running legacy TestFairy | `:v3` |

### Renamed parameters

The 2.x names keep working and print a deprecation warning. Passing an old and a new name with different values fails the lane.

| 2.x name | 3.0 name |
|----------|----------|
| `comment` | `release_notes` |
| `folder_name` | `folder` |
| `testers_groups` | `build_groups` |
| `community_token` | `landing_page_slug` |
| `upload_to_saucelabs` | `sync_to_saucelabs` |

### Parameters API v3 ignores

`metrics`, `options` and `custom` belonged to the TestFairy SDK. `platform` is read only for `.zip` uploads (for example `windows` for a generic file); for `.ipa`, `.apk` and `.aab` the platform comes from the file. Setting one where it is ignored prints a warning and the upload goes ahead without it. With `api_version: :legacy` they are sent as in 2.x.

## Upgrading from 2.x

| What | 2.x | 3.0 |
|------|-----|-----|
| Endpoint | `/api/upload`, key in the `api_key` field | `/api/v3/builds/upload`, key in the `X-API-Key` header |
| API key | Your own key, or a key migrated from TestFairy | Your own App Distribution key only: a migrated TestFairy key gets `HTTP 401` (it still works with `api_version: :legacy`) |
| `team_id` | Needed only when a bundle id is on several of your teams | Required on every upload: add it to the lane |
| Parameter names | `comment`, `folder_name`, `testers_groups`, `community_token` | `release_notes`, `folder`, `build_groups`, `landing_page_slug`; the old names warn |
| Tester groups | Granted the build only when `notify` was on | Granted on every upload; `notify` only sends the email |
| Who `notify` emails | Every tester who can install the build | Same |
| Same version and version code, different file | Replaced the existing build | Fails with `code conflict`: bump the version or version code, or turn on Allow duplicate versions (see Version numbers) |
| Same file uploaded again | Replaced the build and fired the upload webhook | Returns the existing build; no new upload, no webhook, slug and mode not applied |
| `landing_page_mode` not set | Sent as `open`, opening a closed page | Not sent; the page keeps its mode |
| `auto_update` not set | Sent as `off`, ignored by the server | Not sent; the app keeps its setting |
| `auto_update` set by a member | Ignored | Fails with `code auto_update_forbidden`: only account owners and org admins may set it (see Auto-update) |
| Return value | `true`, not the response | The response hash, also in `lane_context` |
| Response | Flat legacy response | The API v3 response plus the 2.x keys rebuilt from it; reading a 2.x key prints a deprecation warning (see Response) |
| Errors | `{status, code, message}` | `{error, error_code}`, `{error, message}` or `{error}`; the plugin raises the code and message either way, and the error in `lane_context` also carries `status`, `code` and `message` |

A server still running legacy TestFairy keeps the 2.x behaviour with `api_version: :legacy`.

## Upgrading from 0.3.x

Your Fastfile keeps working. Three things change:

1. **`upload_to_saucelabs` is deprecated.** Mobile App Distribution reads the field as `sync_to_saucelabs`, so the old name uploaded nothing. Rename it; the plugin warns until you do and sends both field names in the meantime.
2. **Parameters App Distribution ignores now warn** instead of returning `status: ok` as though they applied. See the table above.
3. **A failed upload raises the API's own error.** `UI.user_error!` carries the `code` and `message`, and the full envelope lands in `lane_context`.

## Response

The action returns the upload response, and the same hash is set in `lane_context` as `SAUCELABS_APPDIST_UPLOAD_RESPONSE`:

```ruby
response = saucelabs_appdist(api_key: "...", ipa: "./app.ipa", team_id: 42)
response["build"]["install_url"]
lane_context[SharedValues::SAUCELABS_APPDIST_UPLOAD_RESPONSE]
```

It holds the API v3 response (`status`, `build`, `invalid_groups`, `invalid_build_groups`) and, next to it, the top-level keys plugin 2.x returned, rebuilt from `build`, so a lane that reads them keeps working:

```json
{
  "status": "ok",
  "build": {
    "id": 731,
    "project_id": 12,
    "team_id": 42,
    "appName": "My Demo App",
    "version": "2.0.2",
    "version_code": "57",
    "platform": "ios",
    "install_url": "https://your-org.testfairy.com/install/0123456789abcdef0123456789abcdef",
    "landing_page_slug": null,
    "landing_page_url": null,
    "landing_page_mode": "open",
    "tags": ["nightly"],
    "metadata": { "branch": "main" }
  },
  "invalid_groups": [],
  "invalid_build_groups": [],
  "build_id": "731",
  "project_id": "12",
  "team_id": "42",
  "app_name": "My Demo App",
  "app_version": "2.0.2",
  "platform": "iOS",
  "build_url": "https://your-org.testfairy.com/projects/12",
  "invite_testers_url": "https://your-org.testfairy.com/projects/12",
  "build_specific_landing_page_url": "https://your-org.testfairy.com/install/0123456789abcdef0123456789abcdef",
  "app_url": "https://your-org.testfairy.com/install/0123456789abcdef0123456789abcdef/download",
  "icon_url": "https://your-org.testfairy.com/install/0123456789abcdef0123456789abcdef/icon",
  "landing_page_url": "",
  "download_page_url": "",
  "community_token": "",
  "landing_page_mode": "open",
  "tags": ["nightly"],
  "metadata": { "branch": "main" }
}
```

`build` is shortened above.

### Deprecated response keys

The 2.x top-level keys are deprecated and will be removed in a later major version. Read the API v3 fields under `build` instead. The first time a lane reads a deprecated key, the plugin prints which field to use:

```
Response key `build_id` is deprecated — read `build.id` instead.
```

| 2.x key | API v3 field |
|---------|--------------|
| `build_id`, `project_id`, `team_id` | `build.id`, `build.project_id`, `build.team_id` (numbers, not strings) |
| `app_name`, `app_version`, `file_size` | `build.appName`, `build.version`, `build.file_size` |
| `platform` | `build.platform` (`ios` / `android`) |
| `tags`, `metadata` | `build.tags`, `build.metadata` |
| `landing_page_mode`, `app_description` | `build.landing_page_mode`, `build.app_description` |
| `community_token` | `build.landing_page_slug` |
| `landing_page_url`, `download_page_url` | `build.landing_page_url` |
| `build_specific_landing_page_url` | `build.install_url` |
| `build_url`, `invite_testers_url`, `app_url`, `icon_url` | No equivalent; rebuilt from `build.install_url` |
| `symbols_download_url` | `build.has_symbols`, then `GET /api/v3/builds/<id>/symbols/download` |
| `options`, `has_testfairy_sdk`, `attachments` | No equivalent; fixed 2.x values |

Differences from the 2.x keys:

- `landing_page_url` and `download_page_url` are filled only when the app has a `landing_page_slug`.
- When the app has a slug, `build_specific_landing_page_url` is `/install/<slug>?build=<id>`, and `app_url` and `icon_url` are `nil`: that link carries no build token to build them from.
- `symbols_download_url` links to `GET /api/v3/builds/<id>/symbols/download` when `build.has_symbols` is true, else `null`; `options`, `has_testfairy_sdk` and `attachments` keep their fixed 2.x values (`""`, `false`, `null`).
- `invalid_build_groups` lists `build_groups` names that matched no group. Nothing was granted to them.

## Errors

A failed upload raises a `FastlaneError` naming the API's own code and message, for example:

```
Sauce Labs App Distribution upload failed with code conflict: A build with this version and version code already exists. Bump the version or version code, or delete the existing build first.
```

When the server answered, its error body stays in `lane_context`, as the API sent it plus the 2.x keys `status`, `code` and `message`, so a lane can decide whether to retry. It is cleared at the start of every upload, and stays empty when the lane fails before the server answers (a missing `team_id`, an invalid option, a timeout or no connection):

```ruby
begin
  saucelabs_appdist(api_key: "...", ipa: "./app.ipa", team_id: 42)
rescue FastlaneCore::Interface::FastlaneError
  error = lane_context[SharedValues::SAUCELABS_APPDIST_UPLOAD_ERROR]
  UI.message("#{error['error_code'] || error['error']}: #{error['message'] || error['error']}") if error.is_a?(Hash)
  raise
end
```

A `404` with an HTML page usually means `upload_url` is not an App Distribution host, or the server still runs legacy TestFairy and needs `api_version: :legacy`; the error says so.

Errors you are most likely to meet:

| Code | Meaning |
|------|---------|
| HTTP 401 | Invalid API key. A key migrated from TestFairy works only with `api_version: :legacy`; use your own App Distribution key |
| `unknown_team` | `team_id` is not a team of your organization |
| `conflict` | A different file with this version and version code is already on the app: bump one of them |
| `platform_mismatch` | The file's platform doesn't match the app's |
| `metadata_required` | The file's bundle id could not be read |
| `invalid_metadata` / `metadata_too_long` | A metadata key is empty, or all metadata is over 65,535 bytes |
| `auto_update_forbidden` | `auto_update` set by someone who is not an account owner or org admin; nothing was uploaded |
| HTTP 409 `landing_page_slug is already in use.` | The slug belongs to another app |
| HTTP 400 `Invalid landing_page_slug…` / `Unsupported landing_page_mode…` | Slug or mode malformed |

With `api_version: :legacy` the errors are the legacy ones: `{status, code, message}` with numeric codes, such as `136` for a bundle id on several of your teams.
