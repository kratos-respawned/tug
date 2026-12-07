package message

// Hello is the first line the guest sends after it connects to the helper.
type Hello struct {
	Version string `json:"version"`
}

// Notice is what the helper sends on every connection: the Mac's time and the Mac user's home folder.
type Notice struct {
	Home string `json:"home"`
	Time int64  `json:"time"`
}
