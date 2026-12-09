; SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
; SPDX-FileCopyrightText: 2026 Jeffrey Orlin

; The Windows installer's firewall rules (docs/architecture.md → "Desktop App (Electron)").
; electron-builder includes this file in the NSIS installer by its name and place.
;
; - Without a rule for a program that listens on the network, Windows asks the user whether to allow
;   it, with defaults it chooses, and MyTV and its Caddy are two such programs. The installer adds
;   the rules instead, so Windows never asks: both are allowed on private networks, where the
;   household's phones are, and blocked on public ones, where MyTV has no business being reached.
; - Adding a rule needs administrator rights, which is why the installer installs for all users
;   (`perMachine` in package.json). The portable build has no installer, so Windows still asks there.
; - Each rule is deleted by name before it is added, so reinstalling or upgrading leaves one of each.
;   The uninstaller deletes them; an upgrade runs the old version's uninstaller first, and then this
;   install adds them again.

!macro mytvDeleteFirewallRules
  nsExec::Exec 'netsh advfirewall firewall delete rule name="MyTV"'
  nsExec::Exec 'netsh advfirewall firewall delete rule name="MyTV Caddy"'
!macroend

!macro customInstall
  !insertmacro mytvDeleteFirewallRules
  nsExec::Exec 'netsh advfirewall firewall add rule name="MyTV" dir=in action=allow profile=private program="$INSTDIR\${APP_EXECUTABLE_FILENAME}" enable=yes'
  nsExec::Exec 'netsh advfirewall firewall add rule name="MyTV" dir=in action=block profile=public program="$INSTDIR\${APP_EXECUTABLE_FILENAME}" enable=yes'
  nsExec::Exec 'netsh advfirewall firewall add rule name="MyTV Caddy" dir=in action=allow profile=private program="$INSTDIR\resources\caddy\caddy.exe" enable=yes'
  nsExec::Exec 'netsh advfirewall firewall add rule name="MyTV Caddy" dir=in action=block profile=public program="$INSTDIR\resources\caddy\caddy.exe" enable=yes'
!macroend

!macro customUnInstall
  !insertmacro mytvDeleteFirewallRules
!macroend
