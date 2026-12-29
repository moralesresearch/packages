# file: libnautilus-private/nautilus-file.c
# GLib 2.76 and later warns when a program reads an attribute the file does
# not have; most files have no sort order. Nautilus's directory test aborts
# on that warning.
s/= g_file_info_get_sort_order (info)/= g_file_info_has_attribute (info, G_FILE_ATTRIBUTE_STANDARD_SORT_ORDER) ? g_file_info_get_sort_order (info) : 0/
