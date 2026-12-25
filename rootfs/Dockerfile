# The root filesystem of the distro: base + one profile.
# Docker is only the builder: the container is exported and packed into a
# bootable disk image by scripts/pack.sh. Nothing here runs as a container.
# The steps are in build-rootfs.sh.
# The login window of the graphical profiles, built and tested here (against
# a fake greetd, on a virtual screen): an image is not made with a broken one.
ARG BASE=debian
FROM debian:trixie-slim AS greeter
# As in the last stage: when Debian publishes a new GTK, what is made from it
# (the login window here, the theme below) is made again and not taken from
# the cache.
ARG APT_STAMP=
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      gcc libc6-dev pkg-config libgtk-3-dev libjson-glib-dev xvfb xauth \
 && rm -rf /var/lib/apt/lists/*
COPY greeter /greeter
RUN cd /greeter \
 && flags=$(pkg-config --cflags --libs gtk+-3.0 json-glib-1.0) \
 && gcc -O2 -Wall -Wextra -Werror -o distro-greeter distro-greeter.c $flags \
 && gcc -O1 -Wall -Wextra -Werror -o test-distro-greeter test-distro-greeter.c $flags \
 && xvfb-run -a ./run-tests.sh
# The window of the first start, and what makes its answers true: the same.
COPY firstrun /firstrun
COPY base/overlay/usr/local/sbin/distro-first-run-apply base/overlay/usr/local/sbin/distro-login-asks /firstrun/sbin/
RUN cd /firstrun \
 && flags=$(pkg-config --cflags --libs gtk+-3.0) \
 && gcc -O2 -Wall -Wextra -Werror -o distro-first-run distro-first-run.c $flags \
 && gcc -O1 -Wall -Wextra -Werror -o test-distro-first-run test-distro-first-run.c $flags \
 && xvfb-run -a ./run-tests.sh

# The look of the graphical profiles (branding/look.conf). The two generators
# are tested, against known inputs and against wrong ones; then the GTK theme
# and the pictures are made, and the login window is opened wearing them and
# the filled templates, with every warning of GTK an error: a mistake in
# look.conf or in a style sheet stops here, not at the first login.
FROM greeter AS look
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      python3 libglib2.0-bin librsvg2-bin librsvg2-common \
 && rm -rf /var/lib/apt/lists/*
COPY branding/ /branding/
COPY profiles/desktop/ /desktop/
RUN /branding/test-look.sh \
 && /branding/make-look.sh /made \
 && cp -a /made /worn && cp -a /branding/overlay/. /worn/ \
 && /branding/apply-look.sh /worn /branding/overlay \
 && cp -a /desktop/overlay /filled && LOOK_KEYBOARD=us /branding/apply-look.sh /filled /desktop/overlay \
 && /desktop/test-bluetooth.sh /filled/usr/local/bin/distro-bluetooth \
 && set -a && . /branding/look.conf && set +a \
 && /branding/test-theme.sh /worn \
 && LOOK_ROOT=/worn xvfb-run -a /greeter/run-tests.sh look \
 && LOOK_ROOT=/worn LOOK_GTK=Distro-Indigo-dark LOOK_ACCENT="$LOOK_INDIGO_ACCENT" \
      xvfb-run -a /greeter/run-tests.sh look \
 && LOOK_ROOT=/worn xvfb-run -a /firstrun/run-tests.sh look \
 && /firstrun/test-apply.sh

# Our own files, as a package: the image installs it, and so does "apt
# upgrade" on the systems installed already.
FROM look AS package
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends jq tzdata \
      fonts-inter-variable python3-gi-cairo gir1.2-pango-1.0 \
 && rm -rf /var/lib/apt/lists/*
ARG PROFILE=shell
ARG BASE=debian
ARG DISTRO_ID=distro
ARG DISTRO_NAME=Distro
ARG DISTRO_VERSION=0
ARG DISTRO_LANG=C.UTF-8
ARG DISTRO_TIMEZONE=UTC
ARG DISTRO_KEYBOARD=us
COPY base/ /base/
COPY package/ /package/
COPY bases/ /bases/
COPY profiles/${PROFILE}/ /profile/
RUN /package/build-package.sh /package-out

# scripts/package.sh takes it out from here.
FROM scratch AS package-out
COPY --from=package /package-out/ /

# What is underneath: BASE says which one, and the others are not even fetched.
FROM debian:trixie-slim AS on-debian
FROM ubuntu:26.04 AS on-ubuntu
FROM archlinux:latest AS on-arch

FROM on-${BASE}

ARG BASE=debian
ARG PROFILE=shell
ARG DISTRO_USER=user
ARG DISTRO_AUTOLOGIN=yes
ARG DISTRO_LANG=C.UTF-8
ARG DISTRO_TIMEZONE=UTC
ARG DISTRO_KEYBOARD=us
# A fingerprint of the package indexes (scripts/build.sh): when a package is
# published, the install step runs again instead of coming from the cache.
ARG APT_STAMP=

COPY base/ /tmp/base/
COPY profiles/${PROFILE}/ /tmp/profile/
COPY branding/ /tmp/branding/
COPY bases/ /tmp/bases/
COPY build-rootfs.sh /tmp/build-rootfs.sh
COPY --from=package /package-out/ /tmp/package/
RUN /tmp/build-rootfs.sh && rm -rf /tmp/base /tmp/bases /tmp/profile /tmp/branding /tmp/package /tmp/build-rootfs.sh
