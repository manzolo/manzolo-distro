# The root filesystem of the distro: base + one profile.
# Docker is only the builder: the container is exported and packed into a
# bootable disk image by scripts/pack.sh. Nothing here runs as a container.
# The steps are in build-rootfs.sh.
# The login window of the graphical profiles, built and tested here (against
# a fake greetd, on a virtual screen): an image is not made with a broken one.
FROM debian:trixie-slim AS greeter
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

FROM debian:trixie-slim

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
COPY build-rootfs.sh /tmp/build-rootfs.sh
COPY --from=greeter /greeter/distro-greeter /tmp/greeter/distro-greeter
COPY greeter/distro-greeter-session /tmp/greeter/distro-greeter-session
RUN /tmp/build-rootfs.sh && rm -rf /tmp/base /tmp/profile /tmp/branding /tmp/greeter /tmp/build-rootfs.sh
