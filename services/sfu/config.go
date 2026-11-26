package main

import (
	"errors"
	"fmt"
	"net"
	"os"
	"strconv"
	"strings"
)

type Config struct {
	Addr         string
	PublicIP     string
	APIURL       string
	APISecret    string
	SharedSecret string
	UDPPortMin   uint16
	UDPPortMax   uint16
	STUNURLs     []string
	Debug        bool
}

func LoadConfig() (Config, error) {
	c := Config{
		Addr:         env("SFU_LISTEN", "127.0.0.1:7880"),
		PublicIP:     strings.TrimSpace(os.Getenv("SFU_PUBLIC_IP")),
		APIURL:       strings.TrimSpace(os.Getenv("SFU_API_CALLBACK_URL")),
		APISecret:    strings.TrimSpace(os.Getenv("SFU_API_SECRET")),
		SharedSecret: strings.TrimSpace(os.Getenv("SFU_SHARED_SECRET")),
		STUNURLs:     splitCSV(env("SFU_STUN_URLS", "stun:stun.l.google.com:19302")),
		Debug:        envBool("SFU_DEBUG", false),
	}
	min, err := envUint16("SFU_UDP_PORT_MIN", 50000)
	if err != nil {
		return c, err
	}
	max, err := envUint16("SFU_UDP_PORT_MAX", 60000)
	if err != nil {
		return c, err
	}
	c.UDPPortMin, c.UDPPortMax = min, max

	if c.PublicIP == "" {
		return c, errors.New("SFU_PUBLIC_IP is required")
	}
	if net.ParseIP(c.PublicIP) == nil {
		return c, fmt.Errorf("SFU_PUBLIC_IP %q is not an IP", c.PublicIP)
	}
	if c.APIURL == "" {
		return c, errors.New("SFU_API_CALLBACK_URL is required")
	}
	if c.APISecret == "" {
		return c, errors.New("SFU_API_SECRET is required")
	}
	if c.SharedSecret == "" {
		return c, errors.New("SFU_SHARED_SECRET is required")
	}
	if c.UDPPortMin == 0 || c.UDPPortMax == 0 || c.UDPPortMin > c.UDPPortMax {
		return c, fmt.Errorf("invalid UDP port range %d-%d", c.UDPPortMin, c.UDPPortMax)
	}
	return c, nil
}

func env(name, fallback string) string {
	if v := strings.TrimSpace(os.Getenv(name)); v != "" {
		return v
	}
	return fallback
}

func envBool(name string, fallback bool) bool {
	v := strings.TrimSpace(strings.ToLower(os.Getenv(name)))
	if v == "" {
		return fallback
	}
	return v == "1" || v == "true" || v == "yes" || v == "on"
}

func envUint16(name string, fallback uint16) (uint16, error) {
	v := strings.TrimSpace(os.Getenv(name))
	if v == "" {
		return fallback, nil
	}
	n, err := strconv.ParseUint(v, 10, 16)
	if err != nil {
		return 0, fmt.Errorf("%s: %w", name, err)
	}
	return uint16(n), nil
}

func splitCSV(s string) []string {
	var out []string
	for _, part := range strings.Split(s, ",") {
		if p := strings.TrimSpace(part); p != "" {
			out = append(out, p)
		}
	}
	return out
}
