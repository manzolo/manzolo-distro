# The lists of Debian (base/ and the profile) with the names of Ubuntu.
s/^linux-image-amd64$/linux-image-generic/
s/^firefox-esr$/firefox/
# without the part that writes, the plymouth of Ubuntu crashes with our theme
s/^plymouth$/plymouth\nplymouth-label/
