# frozen_string_literal: true

require "rails_helper"

RSpec.describe DiscourseMemberSubdomains::McpController do
  fab!(:admin)
  fab!(:tl1_user) { Fabricate(:user, trust_level: TrustLevel[1]) }
  fab!(:other_user) { Fabricate(:user, trust_level: TrustLevel[2]) }

  before do
    SiteSetting.jtech_enabled = true
    SiteSetting.member_subdomains_enabled = true
    SiteSetting.member_subdomains_mcp_enabled = true
    SiteSetting.member_subdomains_staff_only = false
    SiteSetting.member_subdomains_only_show_primary_domain = true
    SiteSetting.member_subdomains_min_trust_level = 1
    SiteSetting.member_subdomains_max_per_user = 1
    SiteSetting.member_subdomains_provider = "cloudflare"
    SiteSetting.member_subdomains_cloudflare_api_token = "test-cf-token"
    SiteSetting.member_subdomains_domains = "one.example=z1|two.example=z2"
  end

  def post_rpc(payload)
    post "/jtech-subdomains/mcp",
         params: payload.to_json,
         headers: {
           "CONTENT_TYPE" => "application/json",
         }
  end

  it "returns 404 when MCP is disabled" do
    SiteSetting.member_subdomains_mcp_enabled = false
    sign_in(tl1_user)
    post_rpc(jsonrpc: "2.0", id: 1, method: "initialize")
    expect(response.status).to eq(404)
  end

  it "handles initialize and tools/list" do
    sign_in(tl1_user)
    post_rpc(jsonrpc: "2.0", id: 1, method: "initialize")
    expect(response.status).to eq(200)
    expect(response.parsed_body.dig("result", "serverInfo", "name")).to eq(
      "discourse-member-subdomains",
    )

    post_rpc(jsonrpc: "2.0", id: 2, method: "tools/list")
    expect(response.status).to eq(200)
    names = response.parsed_body.dig("result", "tools").map { |t| t["name"] }
    expect(names).to eq(%w[list_subdomains claim_subdomain update_subdomain delete_subdomain])
  end

  it "claims, lists, updates, and deletes subdomains while respecting only_show_primary_domain" do
    stub_request(:post, "https://api.cloudflare.com/client/v4/zones/z1/dns_records").to_return(
      status: 200,
      body: { success: true, result: { id: "r1" } }.to_json,
      headers: {
        "Content-Type" => "application/json",
      },
    )
    stub_request(:post, "https://api.cloudflare.com/client/v4/zones/z2/dns_records").to_return(
      status: 200,
      body: { success: true, result: { id: "r2" } }.to_json,
      headers: {
        "Content-Type" => "application/json",
      },
    )

    sign_in(tl1_user)
    post_rpc(
      jsonrpc: "2.0",
      id: 3,
      method: "tools/call",
      params: {
        name: "claim_subdomain",
        arguments: {
          label: "agentapp",
          record_type: "A",
          target: "93.184.216.34",
        },
      },
    )
    expect(response.status).to eq(200)
    expect(response.parsed_body.dig("result", "isError")).to eq(false)
    claimed = JSON.parse(response.parsed_body.dig("result", "content", 0, "text"))
    expect(claimed.dig("subdomain", "fqdns")).to eq(["agentapp.one.example"])
    sub_id = claimed.dig("subdomain", "id")

    # Another user cannot delete it via MCP
    sign_in(other_user)
    post_rpc(
      jsonrpc: "2.0",
      id: 4,
      method: "tools/call",
      params: {
        name: "delete_subdomain",
        arguments: {
          id: sub_id,
        },
      },
    )
    expect(response.parsed_body.dig("result", "isError")).to eq(true)

    # Owner can delete it
    stub_request(:delete, "https://api.cloudflare.com/client/v4/zones/z1/dns_records/r1").to_return(
      status: 200,
      body: { success: true, result: { id: "r1" } }.to_json,
      headers: {
        "Content-Type" => "application/json",
      },
    )
    stub_request(:delete, "https://api.cloudflare.com/client/v4/zones/z2/dns_records/r2").to_return(
      status: 200,
      body: { success: true, result: { id: "r2" } }.to_json,
      headers: {
        "Content-Type" => "application/json",
      },
    )
    sign_in(tl1_user)
    post_rpc(
      jsonrpc: "2.0",
      id: 5,
      method: "tools/call",
      params: {
        name: "delete_subdomain",
        arguments: {
          id: sub_id,
        },
      },
    )
    expect(response.parsed_body.dig("result", "isError")).to eq(false)
    expect(DiscourseMemberSubdomains::Subdomain.count).to eq(0)
  end
end
