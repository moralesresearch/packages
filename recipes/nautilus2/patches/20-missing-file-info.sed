# file: libnautilus-private/nautilus-file.c
# GLib 2.76 and later prints a warning when these functions are asked for
# something the file does not have, such as the target of a file that is no
# symbolic link; Nautilus's directory test aborts on it. The general functions
# give the same answers without the warning.
s/g_file_info_get_sort_order (info)/g_file_info_get_attribute_int32 (info, G_FILE_ATTRIBUTE_STANDARD_SORT_ORDER)/
s/g_file_info_get_symlink_target (info)/g_file_info_get_attribute_byte_string (info, G_FILE_ATTRIBUTE_STANDARD_SYMLINK_TARGET)/
s/g_file_info_get_etag (info)/g_file_info_get_attribute_string (info, G_FILE_ATTRIBUTE_ETAG_VALUE)/
s/g_file_info_get_content_type (info)/g_file_info_get_attribute_string (info, G_FILE_ATTRIBUTE_STANDARD_CONTENT_TYPE)/
s/g_file_info_get_size (info)/g_file_info_get_attribute_uint64 (info, G_FILE_ATTRIBUTE_STANDARD_SIZE)/
s/g_file_info_get_is_hidden (info)/g_file_info_get_attribute_boolean (info, G_FILE_ATTRIBUTE_STANDARD_IS_HIDDEN)/
s/g_file_info_get_is_backup (info)/g_file_info_get_attribute_boolean (info, G_FILE_ATTRIBUTE_STANDARD_IS_BACKUP)/
s/g_file_info_get_is_symlink (info)/g_file_info_get_attribute_boolean (info, G_FILE_ATTRIBUTE_STANDARD_IS_SYMLINK)/
