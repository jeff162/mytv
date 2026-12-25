# Setting Up MyTV

> **Note:** These instructions are for the released versions of MyTV. To modify the code or build it yourself, see the [Developer Documentation](./DEVELOPMENT.md).

The sections below describe the installation process for the various configurations. The [README](../README.md#installing-mytv) explains the versions, and how to get the TMDB key.

- [Windows (Installer)](#windows-installer)
- [Windows (Portable)](#windows-portable)
- [macOS](#macos)
- [Linux Desktop (.deb)](#linux-desktop-deb)
- [Linux Desktop (AppImage)](#linux-desktop-appimage)
- [Linux Server (.deb)](#linux-server-deb)
- [Linux Server (Tarball)](#linux-server-tarball)

Then:

- [Set Up Phones and Tablets](#set-up-phones-and-tablets)
- [Using MyTV Away From Home](#using-mytv-away-from-home)
- [Settings](#settings)
- [Backups](#backups)
- [Troubleshooting](#troubleshooting)
- [Moving the Server](#moving-the-server)

## Windows (Installer)

The installed version acts like a standard application and keeps its data in `%APPDATA%\mytv`.

1. Download `MyTV-<version>-Windows-x64-Setup.exe` from the [Releases](https://github.com/jeff162/mytv/releases/latest) page.

2. Run the installer:
   - The first time, Windows says it protected your PC from an unrecognized app.
     - Click **More info**
     - Click **Run anyway**.
   - Windows asks for administrator rights and shows the publisher as unknown. Click **Yes**.

3. Open MyTV. The first time, it opens the **Settings** panel:
   - Enter your TMDB key.
   - Check **Share the TMDB key with devices**.
   - Click **Save**.

4. Click **Hide Settings** to close the panel. The window displays a QR code for the next step.
5. Continue with [Set Up Phones and Tablets](#set-up-phones-and-tablets).

The installer configures the Windows Firewall for MyTV and for Caddy. Both are allowed on private networks and blocked on public ones. You can verify in **Settings → Network & internet** that your Wi-Fi or Ethernet connection is configured as a **Private network**.

**Closing the window:** MyTV keeps running, so devices can still connect. Its icon in the notification area next to the clock opens the window again (click it) or quits MyTV (right-click, then **Exit and shutdown**). Windows may put a new icon in the hidden icons behind **^**; drag it onto the taskbar to keep it in view.

**Location of database and settings:** `%APPDATA%\mytv` (for example `C:\Users\<user>\AppData\Roaming\mytv`). The **Data folder** link in MyTV's window opens it.

**Upgrading:** run the new installer.

**Uninstalling:** remove MyTV in **Add/Remove programs**. To remove the data, delete `%APPDATA%\mytv`.

## Windows (Portable)

There is no installation process. The zip holds a `mytv-bin` folder with the program, and MyTV keeps its data in a `mytv-data` folder next to it.

1. Make a folder for MyTV in your user folder, for example `C:\Users\<you>\MyTV`.

2. Download `MyTV-<version>-Windows-x64-Portable.zip` from the [Releases](https://github.com/jeff162/mytv/releases/latest) page.

3. Right-click the zip and click **Extract All**. Change the folder it suggests to the MyTV folder from step 1, then click **Extract**. MyTV can't run from inside the zip.

4. Double-click `mytv-bin\MyTV.exe` to run:
   - The first time, Windows says it protected your PC from an unrecognized app.
     - Click **More info**
     - Click **Run anyway**.
   - A `mytv-data` folder is created next to `mytv-bin` to hold the database and cache.
   - A **MyTV** shortcut is created next to `mytv-bin`. Use it to start MyTV from now on.

5. Windows asks (individually) whether MyTV and Caddy should be allowed to access Public **and** Private networks:
   - For both, click *more* and uncheck Public so that only private access is allowed.
   - Check in **Settings → Network & internet** that your Wi-Fi or Ethernet connection is a **Private network**.

6. MyTV opens the **Settings** panel:
   - Enter your TMDB key.
   - Check **Share the TMDB key with devices**.
   - Click **Save**.

7. Click **Hide Settings** to close the panel and the window now displays a QR code.
8. Continue with [Set Up Phones and Tablets](#set-up-phones-and-tablets).

**Closing the window:** MyTV keeps running, so devices can still connect. Its icon in the notification area next to the clock opens the window again (click it) or quits MyTV (right-click, then **Exit and shutdown**). Windows may put a new icon in the hidden icons behind **^**; drag it onto the taskbar to keep it in view.

**Location of database and settings:** the `mytv-data` folder next to `mytv-bin`.

**Upgrading:** Quit MyTV, delete the `mytv-bin` folder, and extract the new zip into the MyTV folder as in step 3. The data in `mytv-data` stays as it is.

**Uninstalling:** delete the folder you created for MyTV.

## macOS

MyTV runs on Macs with Apple silicon.

1. Download the `.dmg` from the [Releases](https://github.com/jeff162/mytv/releases/latest) page.

2. Open it and drag MyTV to the Applications folder.

3. Run MyTV. The first time, macOS says it could not verify MyTV:
   - Click **Done**.
   - Open **System Settings → Privacy & Security**.
   - Click **Open Anyway** next to the message about MyTV.

4. macOS asks about network access:
   - Whether MyTV may find and connect to devices on your local network.
     - Click **Allow**, so your phones can find MyTV by name.
   - If the macOS firewall is on, whether Caddy may accept incoming network connections.
     - Click **Allow**.

5. MyTV opens its **Settings** panel:
   - Enter your TMDB key.
   - Check **Share the TMDB key with devices**.
   - Click **Save**.

6. Click **Hide Settings** to close the panel and the window changes to display a QR code.
7. Continue with [Set Up Phones and Tablets](#set-up-phones-and-tablets).

**Closing the window:** MyTV keeps running, so devices can still connect, and its icon leaves the Dock. The MyTV icon in the menu bar opens the window again or quits MyTV.

**Location of database and settings:** `~/Library/Application Support/mytv`. Click the **Data folder** link in MyTV's window to open it in Finder.

**Upgrading:** drag the new version to Applications and replace the old one.

**Uninstalling:** drag MyTV from Applications to the Trash. To remove the data, delete `~/Library/Application Support/mytv` (open it in Finder from the **Data folder** link before deleting the app).

## Linux Desktop (.deb)

The desktop app needs a desktop (virtual or physical) for its display. To run MyTV on a system without one, or from an ssh connection, use the [Linux server](#linux-server-deb) version. The desktop app and the server cannot both be installed. Installing one offers to remove the other. Data is stored in `~/.config/mytv`.

1. Download `MyTV-<version>-Linux-x64.deb` from the [Releases](https://github.com/jeff162/mytv/releases/latest) page.

2. Install it: `sudo apt install ./MyTV-<version>-Linux-x64.deb`.

3. Launch **MyTV** from your applications menu. The first time, it opens the **Settings** panel:
   - Enter your TMDB key.
   - Check **Share the TMDB key with devices**.
   - Click **Save**.

4. Click **Hide Settings** to close the panel and the window changes to display a QR code.
5. Continue with [Set Up Phones and Tablets](#set-up-phones-and-tablets).

**Location of database and settings:** `~/.config/mytv`. The **Data folder** link in MyTV's window displays it in the file manager.

**Upgrading:** `sudo apt install ./MyTV-<version>-Linux-x64.deb` with the new file.

**Uninstalling:** `sudo apt remove mytv`. To remove the data, delete `~/.config/mytv`.

## Linux Desktop (AppImage)

The AppImage is a portable version and keeps everything in a `mytv-data` folder next to it. Like the `.deb`, it needs a desktop.

1. Download `MyTV-<version>-Linux-x64.AppImage` from the [Releases](https://github.com/jeff162/mytv/releases/latest) page and place it in a dedicated folder.

2. Ensure it is executable: `chmod +x MyTV-<version>-Linux-x64.AppImage`.

3. Run it: `./MyTV-<version>-Linux-x64.AppImage`. A `mytv-data` folder is created to hold the database and cache.
   - If it stops with a sandbox error, add the `--no-sandbox` option:
     - `./MyTV-<version>-Linux-x64.AppImage --no-sandbox`.
   - If you see a "FUSE" error, install `libfuse2`:
     - `sudo apt update && sudo apt install libfuse2`.

4. MyTV opens its **Settings** panel:
   - Enter your TMDB key.
   - Check **Share the TMDB key with devices**.
   - Click **Save**.

5. Click **Hide Settings** to close the panel. The window changes to display a QR code.
6. Continue with [Set Up Phones and Tablets](#set-up-phones-and-tablets).

**Location of database and settings:** the `mytv-data` folder next to the AppImage.

**Upgrading:** put the new AppImage in the same folder and delete the old one.

**Uninstalling:** delete the folder you created to hold MyTV.

## Linux Server (.deb)

For a Linux machine or Raspberry Pi (arm64) without a desktop. MyTV runs in the background as the `mytv` service and starts at system boot. The server and the desktop app cannot both be installed. Installing one offers to remove the other.

1. Download `mytv-<version>-server-linux-<arch>.deb` from the [Releases](https://github.com/jeff162/mytv/releases/latest) page: `arm64` for a Raspberry Pi, `x64` for most other machines.

2. Install it: `sudo apt install ./mytv-<version>-server-linux-<arch>.deb`. MyTV starts right away.

3. Edit the settings: `sudo nano /etc/mytv/mytv.env`.
   - Set `TMDB_API_KEY=<your key>`.
   - Remove the `#` in front of `PROVIDE_TMDB_KEY_TO_CLIENTS=true`, so devices can copy the key.

4. Restart MyTV: `sudo systemctl restart mytv`.

5. On another computer, open `http://mytv.local:3000` in a browser:
   - Go to **Settings**.
   - Press **Set Up Another Device** to display the QR code.
   - Continue with [Set Up Phones and Tablets](#set-up-phones-and-tablets).

   Without another computer, `sudo mytv --qr-code` prints the QR code and the HTTPS address in the terminal.

**Location of database and settings:** the data is in `/var/lib/mytv` and the settings are in `/etc/mytv/mytv.env`. `journalctl -u mytv` displays the log file.

**Upgrading:** `sudo apt install ./mytv-<version>-server-linux-<arch>.deb` with the new file.

**Uninstalling:** `sudo apt remove mytv-server`, or `sudo apt purge mytv-server` to remove the settings as well. The data in `/var/lib/mytv` needs to be removed by hand if it is not wanted.

## Linux Server (Tarball)

For a Linux machine or Raspberry Pi (arm64) without a desktop, on a distribution that doesn't use `.deb` packages. Data is stored in `~/.local/share/mytv`.

1. Download `mytv-<version>-server-linux-<arch>.tar.gz` from the [Releases](https://github.com/jeff162/mytv/releases/latest) page: `arm64` for a Raspberry Pi, `x64` for most other machines.

2. Unpack it into a dedicated directory: `tar -xzf mytv-<version>-server-linux-<arch>.tar.gz`.

3. Create the data folder and the settings file: `mkdir -p ~/.local/share/mytv && cp mytv-<version>-server-linux-<arch>/.env.example ~/.local/share/mytv/.env`.

4. Edit `~/.local/share/mytv/.env`.
   - Set `TMDB_API_KEY=<your key>`.
   - Remove the `#` in front of `PROVIDE_TMDB_KEY_TO_CLIENTS=true`, so devices can copy the key.
   - Configure other settings where you want to override the defaults.

5. Start MyTV: `mytv-<version>-server-linux-<arch>/bin/mytv --server`. `mytv-<version>-server-linux-<arch>/bin/mytv --help` lists the available options and shows the data folder, which holds the `.env` file.

6. To configure MyTV to be started at boot, display its systemd unit with `mytv-<version>-server-linux-<arch>/bin/mytv --systemd-unit` and follow the instructions at the top.

7. On another computer, open `http://mytv.local:3000` in a browser:
   - Go to **Settings**.
   - Press **Set Up Another Device** to display the QR code.
   - Continue with [Set Up Phones and Tablets](#set-up-phones-and-tablets).

   Without another computer, `mytv-<version>-server-linux-<arch>/bin/mytv --qr-code` prints the QR code and the HTTPS address in the terminal.

**Location of database and settings:** `~/.local/share/mytv`.

**Upgrading:** overwrite the unpacked folder from the new tarball.

**Uninstalling:** if it starts at boot, run `sudo systemctl disable --now mytv` and delete `/etc/systemd/system/mytv.service`. Then delete the unpacked folder. To remove the data, delete `~/.local/share/mytv`.

## Set Up Phones and Tablets

Devices download the MyTV app from the server's HTTPS address, which the server's QR code opens. The installation procedure varies slightly by device type.

### iPhone and iPad

1. Scan the server's QR code with the Camera and open the link in Safari. Only Safari can install the certificate. If the link opens with a different browser, tap **Open in Safari** to restart in Safari. If nothing happens, tap **Copy address** and paste the address into Safari. Any browser can download the certificate but only Safari offers to add as a profile.

2. Safari warns that the connection is not private.
   - Tap **Show Details**
   - Tap **visit this website**

3. MyTV's first page is an **Install MyTV** checklist. Under **Install the server's certificate**:
   - Tap **Show the Steps**.
   - Tap **Download the certificate** and allow the configuration profile. If it asks you where to save it, you aren't using safari. Change browsers and try again.
   - In Settings, open **General → VPN & Device Management** and install the downloaded profile.
   - In Settings, open **General → About → Certificate Trust Settings** and turn on full trust for the certificate.

4. Close the page and open the address again. The warning should be gone.

5. In Safari (or any browser now) tap **Share**, then **Add to Home Screen**. If the icon is the letter M rather than MyTV's icon, the certificate is not trusted: remove the app, check step 3, and try again.

6. Open MyTV from the Home Screen and create a profile or choose an existing one. Close the browser tabs because the app running in the browser will have a different data store than the one saved to the home screen.

### Android

1. Scan the server's QR code and open the link in Chrome.

2. Chrome warns that the connection is not private. Tap **Advanced**, then **Proceed**.

3. MyTV's first page is an **Install MyTV** checklist. Under **Install the server's certificate**, tap **Show the Steps**:
   - Tap **Download the certificate**.
   - In Settings, search for "CA certificate" (usually under **Security → Encryption & credentials → Install a certificate**).
   - Choose **CA certificate**, confirm the warning, and pick the downloaded file. Android then says the network may be monitored. That is expected for a certificate installed this way.

4. Close Chrome and open the address again. The warning should be gone.

5. In Chrome's menu, tap **Add to Home screen**, then **Install**.

6. Open MyTV from the Home Screen and create a profile or choose an existing one.

### Laptop or Desktop

Any computer on the network can use MyTV at `http://mytv.local:3000` with nothing to set up, but only while the server is running. To use MyTV on a laptop when it isn't connected to the server, install the same app the phones use:

1. In Chrome or Edge, open the server's HTTPS address. It's shown under the QR code, for example `https://mytv.local:3001`.

2. The browser warns that the connection is not private. Click **Advanced**, then **Continue** (or **Proceed**).

3. MyTV's first page is an **Install MyTV** checklist. Under **Install the server's certificate**, click **Show the Steps**, then **Download the certificate**, and trust it:
   - **Windows**: open the Downloads folder and double-click `root-certificate.crt` (if Windows asks which app to use, choose **Crypto Shell Extensions**). Choose **Install Certificate**, then **Current User**, then **Place all certificates in the following store**, **Browse**, and **Trusted Root Certification Authorities**. Any other store appears to work and does not. Accept the security warning. You can also do this from the browser's Manage certificates setting. In newer Chromium-based browsers (Chrome, Edge, Vivaldi) you can add the certificate to the browser itself instead of to Windows, but then only that browser trusts it.
   - **Mac**: open the file, which adds it to Keychain Access. Open the certificate, expand **Trust**, and set **When using this certificate** to **Always Trust**.
   - **Linux**: in the browser's settings, open the certificate manager and its **Authorities** list. Import the file and trust it for identifying websites.

4. Close the browser and open the address again. The warning is gone.

5. Click the install button at the right of the address bar. In Safari on a Mac, choose **File → Add to Dock**.

6. Open MyTV and create a profile or choose an existing one.

### After Setting Up

Every device running MyTV shows the QR code at the bottom of its **Settings**, so the next device can be set up from this one.

If the server shares its TMDB key, the app copies it the first time it connects and says *TMDB API key copied from server*. To fetch it later, or to replace an old key after you change the server's, use the download button beside the key in **Settings > Local Configuration**. Without a shared key, paste your own into the same field and tap **Save Settings**.

If the server's certificate changes, the app on a device will stop working without any error or notice. It will work fine without the server (e.g. in airplane mode) but if the server can be reached the app will presents a blank screen and will refuse to load. Connect to the `http://mytv.local:3000` page, go to settings and it will probably indicate that the server's certificate has changed. If this unexpected you should investigate the cause before continuing. Otherwise, dismiss the warning and use the QR code to repeat the certificate download and installation process. The installed app and the database are fine. Once the new certificate is loaded as trusted, it will start working again.

## Using MyTV Away From Home

The app works anywhere, but it syncs only when it can reach the server, and the `mytv.local` name only works on the home network. To sync away from home, the server needs a name that also works over a VPN. This configuration uses [Tailscale](https://tailscale.com/) for the VPN connection and a DNS server on the home network to hold local names. A Pi-hole or a firewall such as pfSense or OPNsense can provide this service, most routers from an ISP can not.

1. Give the server a fixed address on the home network, either a static address or a DHCP reservation in the router.

2. In the DNS server, add a record for `mytv.home.arpa` with that address. If the server's network name isn't `mytv`, use that name instead, such as `den.home.arpa` for `den`. If something other than `mytv` is used, it needs to be listed in the configuration file so that Caddy is configured correctly. Specify the name in the HTTPS_NAME .env file parameter, for example HTTPS_NAME=den.home.arpa, and restart MyTV. If you run your own Caddy, update its config as well.

3. Install Tailscale on the server and on each phone, tablet and laptop that uses MyTV, all in the same tailnet.

4. Make one machine at home a Tailscale [subnet router](https://tailscale.com/kb/1019/subnets) for the home network. The MyTV server can do it:
   - Advertise the home network's route, for example `sudo tailscale set --advertise-routes=192.168.1.0/24`.
   - Approve the route in the Tailscale admin console.
   - On a Linux laptop, run `sudo tailscale set --accept-routes`. Phones and tablets accept routes already.

5. In the Tailscale admin console, open **DNS** and choose **Add nameserver → Custom**:
   - Enter the DNS server's address.
   - Turn on **Restrict to domain** and enter `home.arpa`.

6. Open MyTV's **Settings**. Once the server finds its new name, the QR code shows it, for example `https://mytv.home.arpa:3001`.

7. A device already set up from `mytv.local` needs the app installed again from the new `mytv.home.arpa` address:
   - While connected to the network, let the app sync.
   - Scan the QR code and install the app. The certificate has not changed, so it doesn't need to be installed.
   - Select your profile, remove the old MyTV icon.
   - Using the web page on the server, update the device which owns the profile

## Settings

Most of the configuration settings are available from desktop app's **Settings** panel:

- **Start at login** (Windows and macOS): MyTV starts at user log in, with its icon in the notification area (the menu bar on a Mac) and no window. Also available in the menu of MyTV's tray icon.  On a Mac, MyTV needs to be in the Applications folder. macOS lists it in **System Settings → General → Login Items**, under **Allow in the Background**.
- **TMDB tab**: the key, with a link to TMDB's page for getting a new one and a **Test** button that asks TMDB whether it accepts the key (a newly saved key is checked automatically). Also the watch region and whether devices can copy the key.
- **Advanced tab**: server name, network name, port, and whether to MyTV starts and manages Caddy. Changes require **Restart MyTV** to take effect.

**Travel mode** is a switch on the main window, below the address, also in the menu of the tray icon for use when connected to a 'foreign' network. After restarting MyTV only responds to requests from a browser on the laptop, so that it cannot be reached by other people if the connections are allowed through the machine's firewall. Phones and tablets cannot connect or sync until travel mode is turned off. The tray icon shows a dot (green on Windows) while other devices can connect, and no dot in travel mode.

All of the setting are listed in [`.env.example`](https://github.com/jeff162/mytv/blob/main/.env.example), and can be set by putting a `.env` file in the data folder. For the server `.deb`, the file is `/etc/mytv/mytv.env`. Changes require restarting MyTV. A portable version also reads a `.env` sitting next to the program, but it also reads the one in `mytv-data` and any conflicts use the version from `mytv-data`.

If a setting is also set as an environment variable at the operating system level before running MyTV, MyTV uses that value instead of the value from the file. The desktop app's Settings panel will the value read-only as it needs to be changed elsewhere.

Common settings:

```env
# Required for show search, release dates, posters, and watch-provider data.
TMDB_API_KEY=your_tmdb_key_here

# Optional: region used for TMDB watch-provider suggestions.
TMDB_WATCH_REGION=US

# Optional: hostname advertised on the local network as http://mytv.local:3000.
MDNS_NAME=mytv

# Optional: friendly name shown to devices when they look for a server.
MYTV_SERVER_NAME=MyTV

# Optional: let devices copy the server's TMDB key into their own settings.
#PROVIDE_TMDB_KEY_TO_CLIENTS=true
```

**Windows:** Ensure the file is named exactly `.env`. If using Notepad, select **"All Files"** as the file type to prevent it from adding `.txt`.

## Backups

The data folder contains the database `mytv.db`, the poster cache in `cache`, and the `.env` settings. When MyTV runs the Caddy it comes with, it also contains a `caddy` folder with the certificate your devices trust.

- **To back up**: shut down the server and copy `mytv.db` and the `caddy` folder to a safe location. If the `caddy` folder is lost, every device has to install a new certificate. The `cache` folder does not need to be backed up: missing images are downloaded again, and it can be deleted anytime.
- **To restore**: shut down the server and put the files back in the data folder.
- **Export Data**: the "Export Data" button in **Settings > Manage Data** creates backups of your library. You can choose a **Complete Backup** (migrating to a new system or restoring all data including profiles and sources) or a **Shows-Only Backup** (useful if two systems which use different sources might want to just share show data).
- **Import Data**: data exported from another MyTV server can be imported here safely. Unlike copying/replacing `mytv.db`, importing a backup does a merge with the existing database, so rename or delete `mytv.db` first if you want to start with a clean slate.
- **The MyTV app on a phone or tablet**: the app keeps its data on the device, inside the browser that installed it, and nowhere else until it connects to a server. A server is the easy backup: once the app syncs with it, a new or reset phone gets everything back by connecting, even if the server is only switched on now and then. Without one, use **Export Data** in the app's **Settings > Manage Data** to save a backup file, and **Import Data** to load it on another device. Deleting the app from an iPhone's Home Screen, or clearing Chrome's data for its address on Android, erases the app's copy.

## Troubleshooting

- **The desktop app doesn't start:** click the **Show Debug Log** button in MyTV's window. You can highlight and copy the text to provide it for support. For the server `.deb`, the log is shown by `journalctl -u mytv`.
- **MyTV is already running:** only one copy of MyTV can use a database at a time, to prevent corrupting it. Starting MyTV again brings the running window to the front instead.
- **`mytv.local` doesn't answer:**
  - Ensure the server's firewall allows **mDNS (UDP port 5353)** and incoming connections on ports **3000** and **3001**.
  - Try using the server's IP address directly (shown in the debug log on startup).
  - If the browser says the server doesn't answer to the name you used, add that name to `ALLOWED_HOSTS` in the settings and restart MyTV. MyTV answers to its IP address, its `.local` and `.home.arpa` names, its HTTPS name and the computer's own name, and refuses the rest so a web page can't use some other name to reach your data.

## Moving the Server

Keep the same network name (`MDNS_NAME`) and ports, and the phones keep their data. Move the server's data with **Export Data** and **Import Data**, or by copying its data folder. Copy the `caddy` folder too, or each device has to trust the new server's certificate.

### Moving From a Development Directory

1. Stop MyTV and remove it from PM2: `pm2 delete mytv && pm2 save`.
2. Install the version you want to move to.
3. Make sure the target version is shut down.
4. Copy `mytv.db` and `.env` from the development directory to where the package keeps them, and start MyTV. The `cache` folder doesn't need to be copied.
   - For the `.deb`:
     - Copy `mytv.db` to `/var/lib/mytv` and `.env` to `/etc/mytv/mytv.env`.
     - Run `sudo chown mytv:mytv /var/lib/mytv/mytv.db`.
     - Start the service: `sudo systemctl start mytv`.
   - For the tarball:
     - Copy both into `~/.local/share/mytv`.
     - Start it: `mytv-<version>-server-linux-<arch>/bin/mytv --server`, or `sudo systemctl start mytv` if it starts at boot.

5. If phones already use a Caddy you set up yourself, either keep it, by adding `RUN_BUNDLED_CADDY=false` to the settings, or stop it and let MyTV run the one it comes with. That one has a new certificate, so each phone then needs to trust it again.
