# Basalt Installer

Build scripts and installer profile for the Basalt Server 1.0
installation image (amd64, offline, no desktop environment).

## Layout

- `build.sh` builds the image with simple-cdd and debian-cd.
- `Dockerfile` and `build-in-container.sh` build inside a
  Debian 13 container.
- `basalt-config/` holds the boot menu theme and the server
  package pool list.
- `simple-cdd/` holds the simple-cdd configuration, profiles
  and the disc end hook.

## Building

The sibling package repositories `basalt-base-settings`,
`basalt-plymouth-theme` and `basalt-rootskel-gtk` must be
checked out next to this repository. Then run:

    ./build-in-container.sh

The finished image and its SHA256 checksum are written to
`output/`.
