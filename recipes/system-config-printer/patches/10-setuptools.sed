# file: Makefile.in
# Python 3.12 dropped distutils; setuptools takes its place, and installs into
# a staging folder only when told that it is one.
s|setup.py install --prefix=$(DESTDIR)$(prefix)|setup.py install --root=$(DESTDIR)/ --prefix=$(prefix) --single-version-externally-managed --record=.installed-files|
