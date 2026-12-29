# Light of Huedot as an RPM.
#
# scripts/package-linux.sh builds once, stages and runs:
#   rpmbuild -bb --nodeps --define "_topdir <dir>" --define "huedot_version <v>" --define "huedot_build <n>" \
#            --define "huedot_stage <staging folder>" linux/packaging/rpm/lightofhuedot.spec
# From a checkout without a staging folder, pass --define "huedot_src <repository>" instead (swift on PATH;
# the swift.org toolchain is not an RPM, hence --nodeps when BuildRequires cannot be met).

%{!?huedot_version: %global huedot_version 1.0.0}
%{!?huedot_build: %global huedot_build 1}
# A Swift program built before rpmbuild runs, already stripped, with its own copy of the Swift libraries:
# no separate debug package and nothing for the post-install scripts to rewrite.
%global debug_package %{nil}
%global __os_install_post %{nil}
%global app_id io.github.xfreebird.LightOfHuedot

Name:           lightofhuedot
Version:        %{huedot_version}
# The build number, without the distribution's tag: one package serves every distribution new enough.
Release:        %{huedot_build}
Summary:        Light shows for Philips Hue lights
License:        MIT
URL:            https://xfreebird.github.io/light-of-huedot/

BuildRequires:  pkgconfig(libadwaita-1) >= 1.5
BuildRequires:  pkgconfig(gtk4) >= 4.14
BuildRequires:  pkgconfig(libsoup-3.0)
BuildRequires:  pkgconfig(libsecret-1)
BuildRequires:  pkgconfig(libpulse-simple)
BuildRequires:  pkgconfig(gstreamer-app-1.0)
BuildRequires:  pkgconfig(zlib)
# The libraries themselves are required by what the program links to; rpmbuild finds that out.
Requires:       hicolor-icon-theme
# GStreamer loads its decoders and the sound output while it runs, so rpmbuild cannot see these: MP3, WAV,
# FLAC and Ogg, and PulseAudio (which PipeWire answers).
Requires:       gstreamer1-plugins-base
Requires:       gstreamer1-plugins-good
# M4A and AAC files of one's own.
Recommends:     gstreamer1-plugin-libav
Recommends:     gnome-keyring

%description
Light of Huedot plays light shows on Philips Hue lights: slow northern lights, a campfire, a thunderstorm,
a turning colour wheel and thirteen more, in a room, a zone or the whole home, and a different one in every
room at the same time. Sixteen of them come with a quiet sound. It has an editor for shows of
your own, which can be shared as a link, a show that follows the microphone, and a demo mode that plays
every show on screen without touching a light.

The app finds the Hue Bridge on the local network and talks to it directly; there is no account. The
bridge's key is kept in the Secret Service (GNOME Keyring, KWallet).

%prep

%build
%if 0%{!?huedot_stage:1}
cd %{huedot_src}/linux && swift build -c release --static-swift-stdlib
%endif

%install
%if 0%{?huedot_stage:1}
mkdir -p %{buildroot}
cp -a %{huedot_stage}/. %{buildroot}/
%else
%{huedot_src}/linux/packaging/install.sh %{buildroot} %{_prefix}
%endif

%files
# The folder as well as the file in it, so that nothing is left when the package is removed.
%dir %{_datadir}/licenses/%{name}
%license %{_datadir}/licenses/%{name}/LICENSE
%{_bindir}/lightofhuedot
%{_datadir}/applications/%{app_id}.desktop
%{_datadir}/metainfo/%{app_id}.metainfo.xml
%{_datadir}/icons/hicolor/*/apps/%{app_id}.png
%{_datadir}/lightofhuedot/

%changelog
* Mon Dec 28 2026 Light of Huedot <packaging@lightofhuedot.invalid> - 1.0.0-1
- The first version for Linux
