package message

type Hello struct {
	Version string `json:"version"`
}

type Notice struct {
	Home string `json:"home"`
	Time int64  `json:"time"`
}
