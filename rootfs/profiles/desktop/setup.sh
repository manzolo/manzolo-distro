#!/bin/sh
# The desktop runs as a normal user, logged in automatically on tty1.
set -eu
useradd --create-home --shell /bin/bash user
