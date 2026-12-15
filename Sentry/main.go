package main

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"errors"
	"log"
	"net"
	"net/http"
	"os"
	"strings"
	"time"
)

type wakePayload struct {
	MacAddress string `json:"macAddress"`
	Broadcast  string `json:"broadcast"`
}

func main() {
	relay := strings.TrimRight(env("SENTRY_RELAY_URL", "http://localhost:8080"), "/")
	token := os.Getenv("SENTRY_TOKEN")
	if token == "" {
		log.Fatal("SENTRY_TOKEN is required")
	}
	defaultBroadcast := env("SENTRY_BROADCAST", "255.255.255.255")

	client := &http.Client{Timeout: 65 * time.Second}
	backoff := time.Second

	for {
		request, err := http.NewRequest(http.MethodGet, relay+"/v1/wake/"+token, nil)
		if err != nil {
			log.Fatal(err)
		}

		response, err := client.Do(request)
		if err != nil {
			log.Printf("relay request failed: %v", err)
			time.Sleep(backoff)
			if backoff < 5*time.Second {
				backoff *= 2
			}
			continue
		}
		backoff = time.Second

		if response.StatusCode == http.StatusNoContent {
			_ = response.Body.Close()
			continue
		}
		if response.StatusCode != http.StatusOK {
			log.Printf("relay status %d", response.StatusCode)
			_ = response.Body.Close()
			time.Sleep(time.Second)
			continue
		}

		var payload wakePayload
		err = json.NewDecoder(response.Body).Decode(&payload)
		_ = response.Body.Close()
		if err != nil {
			log.Printf("decode wake payload: %v", err)
			continue
		}
		if payload.Broadcast == "" {
			payload.Broadcast = defaultBroadcast
		}

		if err := sendMagicPacket(payload.MacAddress, payload.Broadcast); err != nil {
			log.Printf("wake failed: %v", err)
			continue
		}
		log.Printf("wake packet sent to %s via %s", payload.MacAddress, payload.Broadcast)
	}
}

func sendMagicPacket(macAddress, broadcast string) error {
	hw, err := net.ParseMAC(macAddress)
	if err != nil {
		return err
	}
	if len(hw) != 6 {
		return errors.New("expected a 6-byte MAC address")
	}

	packet := make([]byte, 0, 102)
	packet = append(packet, bytes.Repeat([]byte{0xFF}, 6)...)
	for i := 0; i < 16; i++ {
		packet = append(packet, hw...)
	}

	ip := net.ParseIP(broadcast)
	if ip == nil {
		return errors.New("invalid broadcast address")
	}

	conn, err := net.DialUDP("udp4", nil, &net.UDPAddr{IP: ip, Port: 9})
	if err != nil {
		return err
	}
	defer conn.Close()

	_ = conn.SetWriteDeadline(time.Now().Add(2 * time.Second))
	_, err = conn.Write(packet)
	return err
}

func normalizeMAC(value string) (string, error) {
	cleaned := strings.NewReplacer(":", "", "-", "", ".", "", " ", "").Replace(value)
	if len(cleaned) != 12 {
		return "", errors.New("invalid MAC length")
	}
	if _, err := hex.DecodeString(cleaned); err != nil {
		return "", err
	}
	var builder strings.Builder
	for i := 0; i < 12; i += 2 {
		if i > 0 {
			builder.WriteByte(':')
		}
		builder.WriteString(cleaned[i : i+2])
	}
	return builder.String(), nil
}

func env(key, fallback string) string {
	if value := os.Getenv(key); value != "" {
		return value
	}
	return fallback
}
