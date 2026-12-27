FROM debian:trixie
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
    debian-cd xorriso cpio gzip dpkg-dev debhelper build-essential \
    distro-info ca-certificates file python3 curl mtools dosfstools \
    isolinux syslinux-common grub-efi-amd64-bin grub-pc-bin \
    librsvg2-bin \
 && curl -fLO https://deb.debian.org/debian/pool/main/s/simple-cdd/simple-cdd_0.6.10_all.deb \
 && curl -fLO https://deb.debian.org/debian/pool/main/s/simple-cdd/python3-simple-cdd_0.6.10_all.deb \
 && apt-get install -y --no-install-recommends ./simple-cdd_0.6.10_all.deb ./python3-simple-cdd_0.6.10_all.deb \
 && rm -f simple-cdd_0.6.10_all.deb python3-simple-cdd_0.6.10_all.deb
WORKDIR /build
