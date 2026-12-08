package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net"
	"net/http"
	"net/url"
	"time"
)

var dockerAPI = &http.Client{Transport: &http.Transport{
	DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
		return (&net.Dialer{}).DialContext(ctx, "unix", dockerSocket)
	},
}}

type container struct {
	Name   string
	Config struct {
		Image  string
		Labels map[string]string
	}
	State struct {
		Pid        int
		Running    bool
		Restarting bool
		StartedAt  time.Time
	}
	RestartCount int
	Mounts       []struct {
		Type   string
		Source string
	}
}

func inspect(name string) (container, error) {
	var found container
	err := getJSON("/containers/"+url.PathEscape(name)+"/json", &found)
	if err == nil && len(found.Name) > 0 {
		found.Name = found.Name[1:]
	}
	return found, err
}

func running(withLabel string) ([]container, error) {
	path := "/containers/json"
	if withLabel != "" {
		filters, _ := json.Marshal(map[string][]string{"label": {withLabel}})
		path += "?filters=" + url.QueryEscape(string(filters))
	}
	var listed []struct{ Id string }
	if err := getJSON(path, &listed); err != nil {
		return nil, err
	}
	containers := make([]container, 0, len(listed))
	for _, entry := range listed {
		found, err := inspect(entry.Id)
		if err != nil {
			return nil, err
		}
		if found.State.Running {
			containers = append(containers, found)
		}
	}
	return containers, nil
}

func getJSON(path string, into any) error {
	response, err := dockerAPI.Get("http://docker" + path)
	if err != nil {
		return err
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		var failure struct{ Message string }
		json.NewDecoder(response.Body).Decode(&failure)
		return fmt.Errorf("%s", failure.Message)
	}
	return json.NewDecoder(response.Body).Decode(into)
}
