# The .rpm carries the files of the .deb. scripts/build-rpm.sh passes their
# directory as payload and the version as deb_version; rpmbuild adds the
# libraries the program links.
Name:           monkeyspaw
Version:        %{deb_version}
Release:        1
Summary:        Pick and fill prompts from a Markdown library
License:        Unlicense AND MIT AND (Apache-2.0 WITH Swift-exception) AND Unicode-3.0
URL:            https://github.com/L-K-M/MonkeysPaw
# Desktop shortcuts start the app with gapplication and are set with gsettings.
Requires:       /usr/bin/gapplication
Requires:       /usr/bin/gsettings
# Keyring storage, typing into other windows and terminal detection on X11.
Recommends:     /usr/bin/secret-tool
Recommends:     ydotool
Recommends:     xdotool
Recommends:     /usr/bin/xprop

%description
Summon the panel with a desktop shortcut, pick a prompt and fill its
placeholders, then paste the result into the text field you were using.
Prompts are Markdown files with YAML front matter that you can edit with
your own tools.

%install
mkdir -p %{buildroot}
cp -a %{payload}/. %{buildroot}/

%files
%{_bindir}/monkeyspaw
%{_datadir}/applications/ch.lkmc.monkeyspaw.desktop
%{_datadir}/dbus-1/services/ch.lkmc.monkeyspaw.service
%{_datadir}/icons/hicolor/*/apps/ch.lkmc.monkeyspaw.png
%{_datadir}/monkeyspaw
%dir %{_datadir}/doc/monkeyspaw
%license %{_datadir}/doc/monkeyspaw/copyright
%license %{_datadir}/doc/monkeyspaw/Third-Party-Notices.txt
