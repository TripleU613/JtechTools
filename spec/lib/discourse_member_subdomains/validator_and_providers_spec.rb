# frozen_string_literal: true

require "rails_helper"

RSpec.describe DiscourseMemberSubdomains::Validator do
  before do
    SiteSetting.jtech_enabled = true
    SiteSetting.member_subdomains_enabled = true
    SiteSetting.member_subdomains_domains = "alpha.example=zone1|beta.example=zone2"
  end

  describe ".validate_label!" do
    it "accepts valid lowercase labels" do
      expect(described_class.validate_label!("my-site1")).to eq("my-site1")
    end

    it "rejects too short, leading/trailing hyphens, consecutive hyphens, and reserved names" do
      %w[ab -abc abc- a--b www admin forums].each do |bad|
        expect { described_class.validate_label!(bad) }.to raise_error(
          DiscourseMemberSubdomains::ValidationError,
        )
      end
    end
  end

  describe ".validate_target!" do
    it "accepts public IPv4, public IPv6, and public CNAME targets" do
      expect(described_class.validate_target!("A", "93.184.216.34")).to eq("93.184.216.34")
      expect(described_class.validate_target!("AAAA", "2606:2800:220:1:248:1893:25c8:1946")).to eq(
        "2606:2800:220:1:248:1893:25c8:1946",
      )
      expect(described_class.validate_target!("CNAME", "alice.github.io")).to eq("alice.github.io")
    end

    it "rejects private, loopback, and reserved IPs" do
      %w[127.0.0.1 10.0.0.1 192.168.1.1 172.16.0.5 169.254.169.254 0.0.0.0].each do |ip|
        expect { described_class.validate_target!("A", ip) }.to raise_error(
          DiscourseMemberSubdomains::ValidationError,
        )
      end

      %w[::1 fe80::1 fc00::1 ::ffff:127.0.0.1].each do |ip|
        expect { described_class.validate_target!("AAAA", ip) }.to raise_error(
          DiscourseMemberSubdomains::ValidationError,
        )
      end
    end

    it "rejects CNAMEs pointing to the forum host, member domains, or blocked targets" do
      SiteSetting.member_subdomains_blocked_targets = "blocked.net"

      [
        Discourse.current_hostname,
        "sub.#{Discourse.current_hostname}",
        "alpha.example",
        "foo.beta.example",
        "evil.blocked.net",
        "localhost",
        "box.local",
        "1.2.3.4",
      ].each do |bad|
        expect { described_class.validate_target!("CNAME", bad) }.to raise_error(
          DiscourseMemberSubdomains::ValidationError,
        )
      end
    end
  end
end

RSpec.describe DiscourseMemberSubdomains::Providers::Cloudflare do
  let(:domain) { DiscourseMemberSubdomains::DomainConfig.new(name: "alpha.example", zone_id: "z1") }
  let(:provider) { described_class.new(api_token: "cf-token") }

  it "creates unproxied DNS records via Cloudflare API" do
    stub =
      stub_request(:post, "https://api.cloudflare.com/client/v4/zones/z1/dns_records").with(
        headers: {
          "Authorization" => "Bearer cf-token",
        },
        body:
          hash_including(
            "type" => "A",
            "name" => "alice.alpha.example",
            "content" => "93.184.216.34",
            "proxied" => false,
          ),
      ).to_return(
        status: 200,
        body: { success: true, result: { id: "rec-1" } }.to_json,
        headers: {
          "Content-Type" => "application/json",
        },
      )

    id = provider.upsert(domain, label: "alice", record_type: "A", target: "93.184.216.34")
    expect(id).to eq("rec-1")
    expect(stub).to have_been_requested
  end

  it "deletes records and tolerates 404" do
    stub_request(
      :delete,
      "https://api.cloudflare.com/client/v4/zones/z1/dns_records/rec-1",
    ).to_return(status: 404, body: "")

    expect {
      provider.delete(domain, record_id: "rec-1", label: "alice", record_type: "A")
    }.not_to raise_error
  end
end

RSpec.describe DiscourseMemberSubdomains::Providers::Powerdns do
  let(:domain) { DiscourseMemberSubdomains::DomainConfig.new(name: "alpha.example", zone_id: nil) }
  let(:provider) do
    described_class.new(base_url: "https://dns.example.net/api/v1/servers/localhost", api_key: "k")
  end

  it "patches RRsets with canonical names" do
    stub =
      stub_request(
        :patch,
        "https://dns.example.net/api/v1/servers/localhost/zones/alpha.example.",
      ).with(
        headers: {
          "X-API-Key" => "k",
        },
        body:
          hash_including(
            "rrsets" => [
              hash_including(
                "name" => "alice.alpha.example.",
                "type" => "CNAME",
                "changetype" => "REPLACE",
                "records" => [{ "content" => "alice.github.io.", "disabled" => false }],
              ),
            ],
          ),
      ).to_return(status: 204, body: "")

    id = provider.upsert(domain, label: "alice", record_type: "CNAME", target: "alice.github.io")
    expect(id).to eq("CNAME:alice.alpha.example.")
    expect(stub).to have_been_requested
  end
end
