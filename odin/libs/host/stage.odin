package host

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:time"

STAGE_DIR_NAME :: "volt-user-hot"

// Copies `built_path` to a unique file under `<parent>/volt-user-hot/` so the build artifact
// stays overwriteable on Windows while the process keeps a mapped copy.
stage_user_library :: proc(built_path: string, allocator := context.allocator) -> (staged: string, ok: bool) {
	if !os.exists(built_path) || os.is_dir(built_path) {
		return "", false
	}
	parent := filepath.dir(built_path)
	stage_dir, join_err := filepath.join({parent, STAGE_DIR_NAME}, context.temp_allocator)
	if join_err != nil {
		return "", false
	}
	if err := os.make_directory_all(stage_dir); err != nil && !os.exists(stage_dir) {
		return "", false
	}
	stamp := time.to_unix_nanoseconds(time.now()) / 1_000_000
	name := fmt.tprintf("user-%d-%d-%s", os.get_pid(), stamp, filepath.base(built_path))
	dest, dest_err := filepath.join({stage_dir, name}, allocator)
	if dest_err != nil {
		return "", false
	}
	if os.copy_file(dest, built_path) != nil {
		delete(dest)
		return "", false
	}
	return dest, true
}

// Deletes staged copies in `stage_dir` except those listed in `keep`. Mapped files may fail to
// delete on Windows; failures are ignored.
prune_stale_staged_user_libraries :: proc(stage_dir: string, keep: []string) {
	if !os.exists(stage_dir) || !os.is_dir(stage_dir) {
		return
	}
	infos, err := os.read_all_directory_by_path(stage_dir, context.temp_allocator)
	if err != nil {
		return
	}
	for info in infos {
		if info.type == .Directory {
			continue
		}
		path := info.fullpath
		kept := false
		for k in keep {
			if paths_equal(path, k) {
				kept = true
				break
			}
		}
		if !kept {
			_ = os.remove(path)
		}
	}
}

@(private)
paths_equal :: proc(a, b: string) -> bool {
	return strings.equal_fold(a, b)
}
