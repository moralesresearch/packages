# file: gnome-panel/Makefile.in
# gnome-panel-add is a Python 2 program that needs GConf's Python 2 module.
# Neither exists any more, so it could not start; nothing in the panel uses it.
s/^libexec_SCRIPTS = gnome-panel-add$/libexec_SCRIPTS =/
