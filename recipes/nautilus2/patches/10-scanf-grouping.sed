# file: libnautilus-private/nautilus-file-operations.c
# The ' flag in a scanf format is a GNU extension. On illumos the number in
# "foo (13th copy)" is not read, so a copy of it is named "foo (copy)" and can
# clash with an existing file. Nautilus's own self-test catches this.
/scanf/s/%'d/%d/g
