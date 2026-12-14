package main

import (
	"encoding/json"
	"errors"
	"flag"
	"io"
	"net"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
)

type configuration struct {
	Listen string `json:"listen"`
	Issuer string `json:"issuer"`
	ClientID string `json:"client_id"`
	Audience string `json:"audience"`
	SecretEnvironment string `json:"secret_environment"`
	Development bool `json:"development"`
	Secret string `json:"-"`
}

func readConfig() (configuration, error) {
	exe, err := os.Executable()
	if err != nil { return configuration{}, err }
	path := flag.String("config", filepath.Join(filepath.Dir(exe), "config.json"), "Configuration file")
	flag.Parse()
	return loadConfig(*path)
}

func loadConfig(path string) (configuration, error) {
	var c configuration
	f, err := os.Open(path)
	if err != nil { return c, err }
	defer f.Close()
	info, err := f.Stat()
	if err != nil || info.Size() > 16384 { return c, errors.New("invalid configuration size") }
	d := json.NewDecoder(f)
	d.DisallowUnknownFields()
	if d.Decode(&c) != nil || d.Decode(new(any)) != io.EOF { return c, errors.New("invalid configuration JSON") }
	c.Issuer = strings.TrimRight(c.Issuer, "/")
	u, err := url.Parse(c.Issuer)
	if err != nil || u.Hostname() == "" || u.User != nil || u.RawQuery != "" || u.Fragment != "" || u.Path == "" ||
		(u.Scheme != "https" && !(c.Development && u.Scheme == "http" && u.Hostname() == "127.0.0.1")) {
		return c, errors.New("issuer must be an HTTPS realm URL (loopback HTTP only in development)")
	}
	host, port, err := net.SplitHostPort(c.Listen)
	number, portErr := strconv.Atoi(port)
	if err != nil || host != "127.0.0.1" || portErr != nil || number < 1 || number > 65535 {
		return c, errors.New("listen must be a loopback address and valid port; use an HTTPS reverse proxy")
	}
	if c.ClientID == "" || c.Audience == "" || c.SecretEnvironment == "" { return c, errors.New("missing OIDC configuration") }
	c.Secret = os.Getenv(c.SecretEnvironment)
	if c.Secret == "" { return c, errors.New("missing configured OIDC client secret environment variable") }
	return c, nil
}
