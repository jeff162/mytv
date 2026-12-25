# Client Differences

The React web app is the behavioral reference, and the Flutter app follows its show-management rules.
A client may differ where its platform calls for it. Every such difference is
listed here with its reason, so it is a choice rather than drift: a difference that is not listed is a
bug in one client. Add an entry when you make one, and remove it when the clients converge.

Rules that both clients must compute the same way are held by shared fixtures in `test/fixtures/`, read
by a server test and a Flutter test (see [DEVELOPMENT.md](DEVELOPMENT.md#shared-fixtures)). Where each
page lives in both clients is under _Practical Entry Points_ in [PROJECT_OVERVIEW.md](PROJECT_OVERVIEW.md#practical-entry-points).

## Working without a server

The Flutter app keeps its own database and works offline; the web app needs the server for everything
([sync.md](sync.md)). So where the web turns a page or action off
while the server cannot be reached, Flutter does the work on the device and syncs it later:

- Add Title and Find on TMDB search TMDB directly, and Add Title and Update Progress also fetch directly
  the episodes of a season stored without them.
- Friends share codes are built on the device.
- Profile and Shows-Only backups, Merge & Update, Import as Recommendations, and Replace and Delete All
  My Data for a profile only on the device, run on the device.
- Joining or leaving the household source list works offline while the device holds that list.
- Settings Refresh fetches from TMDB on the device, so without a TMDB key it says so instead.

What still needs the server in Flutter, turned off with the reason while offline: the Household share
tab, the household inbox's Accept and Decline (a send can only arrive through the server), Full Server
Backup, and Replace and Delete All My Data for a profile on the server.

## Look

- **Dark mode.** Both follow the device setting, but Flutter's dark mode looks native to the device
  (Apple's dark system colors on iPhone and Mac, Material's elsewhere) rather than like the web's. Light
  mode matches the web. Colors come from `MyTvPalette` roles in `lib/src/theme/mytv_palette.dart`.
  Windows uses the Material look for now ([backlog](backlog/misc.md#windows-dark-palette)).
- **Connection state.** The web shows an "Offline Mode" bar while the server cannot be reached. Offline
  is Flutter's normal state, so it shows a green dot on the profile button instead: at the top when this
  profile syncs with the server, at the bottom when only the device is connected. A bar appears only
  when this profile's copy was kept on the device after a reset; tapping it offers the reload.

## Profiles

- **Local to device.** The profile editor offers Sync with server or Local to device (a private
  profile), because only an installed app can keep a profile off the server
  ([backlog](backlog/profiles.md)). Such a profile can use the household source list while another
  profile does, but cannot start one.
  The device a server profile belongs to can take it local the same way, which the web app cannot,
  having no copy of its own to keep.
- **Belongs to.** Only the web app's profile editor changes who a profile belongs to: a device that
  has synced it recently, or none (unowned). Flutter shows the owner when Local to device is locked, and
  tells the user when a profile no longer belongs to their device
  ([sync.md](sync.md)).
- **Profile chooser.** Flutter adds the device name to a profile that belongs to a device, to tell same-named
  profiles apart, and marks a profile that is private or waiting to join the server.
- **Delete profile (not yet the same).** Flutter's Delete removes a server profile from this device
  only; the web's removes it from the server. Deleting from a device waits on the server knowing which
  devices use a profile ([backlog](backlog/profiles.md#questions-to-settle)).
- **A profile the server no longer has.** The web app returns to the profile chooser and says the
  profile isn't on the server anymore, dropping changes it queued offline for that profile, because it
  holds no copy of its own. Flutter keeps the profile on the device as private, with its data, unless
  the device it belongs to took it local ([architecture.md](architecture.md#authentication--identity-model)).

## Sharing

- **Share Message.** Bundle Ready has Share Message, and the review dialog's share button opens the
  device's share sheet, because sending through a messaging app is what phones do natively. Linux, with
  no share sheet, copies as the web does.
- **Tagged sends.** Flutter records a tagged send on Copy or Share Message, the web on Copy.
- **Friend Network header** has no profile button: switching profile under the open sheet would leave it
  listing the previous profile's friends.

## Settings and Manage Data

- **Local Configuration** (device name, server connection, TMDB key, sync controls) is Flutter's alone,
  since it belongs to the installed app.
- **About** adds View licenses, because Flutter must show its bundled packages' licenses.
- **Checking for new releases.** Flutter can ask GitHub itself when it has been away from the server, and
  has its own setting when it has no server ([architecture.md](architecture.md#checking-for-a-new-release)).
- **Manage Data offline** keeps both sections, turning off only what needs the server (above).
- **Clear Device Data** follows Delete All My Data, because a device can hold profiles on no server and
  nothing else removes them.
- **Import.** A Full Server Backup is pointed at the web app. There is no other-install warning, since
  a profile import never changes the server's install id. The message afterwards counts
  what was added and updated.
- **Export.** Linux, which has no share sheet, saves to Downloads.

## Show dialogs

- **Unaired episodes.** Update Progress and Add Title do not let an episode that has not aired be picked
  as watched up to here; the web allows it. Add Title also names its episodes, where the web lists
  numbers.
- **Service picker** opens its list in place below the field rather than floating over the dialog,
  because the field sits near the foot of a scrolling dialog and a floating list would run off a phone
  screen.
- **Add Title Enter** takes the first result not already in the library, where the web takes TMDB's
  first result.
