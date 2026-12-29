# file: qpdf/test_completion.cc
# illumos defines struct winsize and TIOCSWINSZ here.
s/^# include <sys.ioctl.h>/&\n# include <sys\/termios.h>/
