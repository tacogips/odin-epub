#+test
package epub

import "core:testing"

@(test)
zip_member_names :: proc(t: ^testing.T) {
	valid := []string{"chapter.xhtml", "OEBPS/日本.xhtml", "a/%2e%2e/b", "dir/"}
	for name in valid {
		_, ok := zip_name_key(name)
		testing.expect(t, ok)
	}
	invalid := []string{"", "/", "/a", "a//b", "a//", ".", "..", "a/./b", "a/../b", "C:x", "a\\b", "a\x00b", "a\x7fb", "\xff"}
	for name in invalid {
		_, ok := zip_name_key(name)
		testing.expect(t, !ok)
	}
	file, file_ok := zip_name_key("dir")
	directory, dir_ok := zip_name_key("dir/")
	testing.expect(t, file_ok && dir_ok && file == directory)
}
