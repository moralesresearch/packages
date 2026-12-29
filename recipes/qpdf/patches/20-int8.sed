# file: libtests/objects.cc
# int8_t is char on illumos, and C++ does not count char as a number type.
/cerr/!s/\bint8_t\b/signed char/g
