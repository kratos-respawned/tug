package message

import (
	"bytes"
	"encoding/json"
	"os"
	"testing"
)

// The helper's tests in Tests/tugvmTests read the same files.
func TestMessagesMatchTheHelper(t *testing.T) {
	hello, err := os.ReadFile("testdata/hello.json")
	if err != nil {
		t.Fatal(err)
	}
	var sent bytes.Buffer
	if err := json.NewEncoder(&sent).Encode(Hello{Version: "1"}); err != nil {
		t.Fatal(err)
	}
	if sent.String() != string(hello) {
		t.Errorf("hello is %q, the helper expects %q", sent.String(), hello)
	}

	notice, err := os.ReadFile("testdata/notice.json")
	if err != nil {
		t.Fatal(err)
	}
	var received Notice
	if err := json.Unmarshal(notice, &received); err != nil {
		t.Fatal(err)
	}
	if want := (Notice{Home: "/Users/kratos", Time: 1796648400123456789}); received != want {
		t.Errorf("notice read as %+v, want %+v", received, want)
	}
}
