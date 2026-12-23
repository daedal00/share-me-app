package main

import (
	"os"
	"path/filepath"
	"testing"
)

func TestBackupIsNeverOverALiveFile(t *testing.T) {
	dir := t.TempDir()
	t.Chdir(dir)
	for _, name := range []string{"shared.db", "shareme.db", "odd.part", "old backup.db"} {
		if err := os.WriteFile(name, nil, 0o600); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.Symlink(dir, filepath.Join(dir, "link")); err != nil {
		t.Fatal(err)
	}
	for path, isFine := range map[string]bool{
		"": true, "backup.db": true, "old backup.db": true, "missing/shared.db": true,
		"shared.db": false, "./shared.db": false, filepath.Join(dir, "shared.db"): false, "link/shared.db": false, "shareme.db": false, "odd": false,
	} {
		if err := checkBackup(path, "shareme.db", "shared.db", "odd.part"); (err == nil) != isFine {
			t.Errorf("%q: %v", path, err)
		}
	}
}
