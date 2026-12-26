#!/bin/sh
# Builds the apt repository for the wings command line from a published release: a .deb for amd64 and arm64
# and the signed index. The result is a static folder for any web server.
#
#   Scripts/build-apt-repository.sh 0.1.2 <output folder>
#
# Runs on Debian or Ubuntu with curl, gnupg and apt-utils. Signs with the secret key in the gpg keyring
# (APT_SIGNING_KEY names it if there are several).
set -eu
[ $# = 2 ] || { echo "usage: $0 <version> <output folder>" >&2; exit 2; }
VERSION=$1
RELEASE="https://github.com/CodebyCR/Wings/releases/download/$VERSION"
KEY=${APT_SIGNING_KEY:-$(gpg --batch --list-secret-keys --with-colons | awk -F: '$1 == "fpr" { print $10; exit }')}
[ -n "$KEY" ] || { echo "no secret key to sign with" >&2; exit 1; }
mkdir -p "$2"
OUT=$(cd "$2" && pwd)
[ -z "$(ls -A "$OUT")" ] || { echo "$OUT is not empty" >&2; exit 1; }
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
umask 022

cd "$TMP"
curl -fsSLO "$RELEASE/SHA256SUMS"
mkdir -p "$OUT/pool"
for arch in amd64 arm64; do
  case $arch in amd64) machine=x86_64 ;; arm64) machine=aarch64 ;; esac
  name="wings-$VERSION-linux-$machine"
  curl -fsSLO "$RELEASE/$name.tar.gz"
  grep " $name.tar.gz\$" SHA256SUMS | sha256sum -c -
  tar -xzf "$name.tar.gz"

  root="$TMP/deb-$arch"
  doc="$root/usr/share/doc/wings"
  mkdir -p "$root/DEBIAN" "$root/usr/bin" "$doc"
  install -m 755 "$name/wings" "$root/usr/bin/wings"
  install -m 644 "$name/LICENSE" "$doc/copyright"
  install -m 644 "$name"/licenses/* "$doc/"
  # Building an app needs WebKitGTK's headers, and Swift, which isn't in Debian or Ubuntu's own packages.
  cat > "$root/DEBIAN/control" <<CONTROL
Package: wings
Version: $VERSION
Architecture: $arch
Maintainer: CodebyCR <CodebyCR@users.noreply.github.com>
Installed-Size: $(du -sk "$root/usr" | cut -f1)
Depends: libc6 (>= 2.35), libgcc-s1, libstdc++6 (>= 12)
Recommends: libwebkitgtk-6.0-dev
Section: devel
Priority: optional
Homepage: https://github.com/CodebyCR/Wings
Description: command-line tool for Wings, a framework for desktop apps in Swift
 Creates, runs and builds Wings projects: desktop apps whose interface runs in
 the system's web view and whose logic is written in Swift.
 Building apps needs a Swift toolchain from https://www.swift.org/install.
CONTROL
  dpkg-deb --root-owner-group --build "$root" "$OUT/pool/wings_${VERSION}_$arch.deb" >/dev/null
done

cd "$OUT"
for arch in amd64 arm64; do
  mkdir -p "dists/stable/main/binary-$arch"
  apt-ftparchive --arch $arch packages pool > "dists/stable/main/binary-$arch/Packages"
  gzip -9nk "dists/stable/main/binary-$arch/Packages"
done
apt-ftparchive -o APT::FTPArchive::Release::Origin=Wings -o APT::FTPArchive::Release::Label=Wings \
  -o APT::FTPArchive::Release::Suite=stable -o APT::FTPArchive::Release::Codename=stable \
  -o APT::FTPArchive::Release::Architectures="amd64 arm64" -o APT::FTPArchive::Release::Components=main \
  release dists/stable > "$TMP/Release"
mv "$TMP/Release" dists/stable/Release
gpg --batch --yes --local-user "$KEY" --clearsign --output dists/stable/InRelease dists/stable/Release
gpg --batch --yes --local-user "$KEY" --armor --detach-sign --output dists/stable/Release.gpg dists/stable/Release
gpg --batch --yes --output wings.gpg --export "$KEY"
echo "$OUT: wings $VERSION for amd64 and arm64, signed by $KEY"
