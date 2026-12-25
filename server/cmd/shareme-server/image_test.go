package main

import (
	"os"
	"regexp"
	"testing"
)

// A new volume takes its owner from the folder in the image. Without one it's root's, and the server,
// which isn't root, can't write there: every backup would fail.
func TestImageFoldersAreTheServersToWrite(t *testing.T) {
	dockerfile, err := os.ReadFile("../../Dockerfile")
	if err != nil {
		t.Fatal(err)
	}
	for _, folder := range []string{"data", "backup"} {
		owned := regexp.MustCompile(`(?m)^COPY .*--chown=nonroot:nonroot .*/out/` + folder + ` /` + folder + `$`)
		if !owned.Match(dockerfile) {
			t.Errorf("the image has no /%s that the server can write to", folder)
		}
	}
}
