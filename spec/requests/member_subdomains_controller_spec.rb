# frozen_string_literal: true

require "rails_helper"

RSpec.describe DiscourseMemberSubdomains::SubdomainsController do
  fab!(:admin)
  fab!(:tl0_user) { Fabricate(:user, trust_level: TrustLevel[0]) }
  fab!(:tl1_user) { Fabricate(:user, trust_level: TrustLevel[1]) }
  fab!(:other_user) { Fabricate(:user, trust_level: TrustLevel[2]) }

  let(:domains_setting) { "one.example=z1|two.example=z2|three.example=z3" }

  before do
    SiteSetting.jtech_enabled = true
    SiteSetting.member_subdomains_enabled = true
    SiteSetting.member_subdomains_staff_only = false
    SiteSetting.member_subdomains_min_trust_level = 1
    SiteSetting.member_subdomains_max_per_user = 1
    SiteSetting.member_subdomains_provider = "cloudflare"
    SiteSetting.member_subdomains_cloudflare_api_token = "test-cf-token"
    SiteSetting.member_subdomains_domains = domains_setting
  end

  def stub_cf_create(zone_id, record_id)
    stub_request(
      :post,
      "https://api.cloudflare.com/client/v4/zones/#{zone_id}/dns_records",
    ).to_return(
      status: 200,
      body: { success: true, result: { id: record_id } }.to_json,
      headers: {
        "Content-Type" => "application/json",
      },
    )
  end

  def stub_cf_update(zone_id, record_id)
    stub_request(
      :put,
      "https://api.cloudflare.com/client/v4/zones/#{zone_id}/dns_records/#{record_id}",
    ).to_return(
      status: 200,
      body: { success: true, result: { id: record_id } }.to_json,
      headers: {
        "Content-Type" => "application/json",
      },
    )
  end

  def stub_cf_delete(zone_id, record_id)
    stub_request(
      :delete,
      "https://api.cloudflare.com/client/v4/zones/#{zone_id}/dns_records/#{record_id}",
    ).to_return(
      status: 200,
      body: { success: true, result: { id: record_id } }.to_json,
      headers: {
        "Content-Type" => "application/json",
      },
    )
  end

  describe "switches and permissions" do
    it "returns 404 when disabled or master switch is off" do
      sign_in(admin)
      SiteSetting.member_subdomains_enabled = false
      get "/jtech-subdomains.json"
      expect(response.status).to eq(404)

      SiteSetting.member_subdomains_enabled = true
      SiteSetting.jtech_enabled = false
      get "/jtech-subdomains.json"
      expect(response.status).to eq(404)
    end

    it "restricts viewing and claiming to staff when staff_only is true" do
      SiteSetting.member_subdomains_staff_only = true

      sign_in(tl1_user)
      get "/jtech-subdomains.json"
      expect(response.status).to eq(403)
      post "/jtech-subdomains.json",
           params: {
             label: "alice",
             record_type: "A",
             target: "93.184.216.34",
           }
      expect(response.status).to eq(403)

      stub_cf_create("z1", "r1")
      stub_cf_create("z2", "r2")
      stub_cf_create("z3", "r3")
      sign_in(admin)
      post "/jtech-subdomains.json",
           params: {
             label: "alice",
             record_type: "A",
             target: "93.184.216.34",
           }
      expect(response.status).to eq(201)
    end

    it "blocks users below min_trust_level and allows TL1+" do
      sign_in(tl0_user)
      post "/jtech-subdomains.json",
           params: {
             label: "alice",
             record_type: "A",
             target: "93.184.216.34",
           }
      expect(response.status).to eq(403)
    end
  end

  describe "CRUD and 3-domain mirroring" do
    it "mirrors create, update, and delete across all configured domains" do
      c1 = stub_cf_create("z1", "r1")
      c2 = stub_cf_create("z2", "r2")
      c3 = stub_cf_create("z3", "r3")

      sign_in(tl1_user)
      post "/jtech-subdomains.json",
           params: {
             label: "alice",
             record_type: "A",
             target: "93.184.216.34",
           }
      expect(response.status).to eq(201)
      expect(c1).to have_been_requested
      expect(c2).to have_been_requested
      expect(c3).to have_been_requested

      body = response.parsed_body
      id = body.dig("subdomain", "id")
      expect(body.dig("subdomain", "fqdns")).to eq(
        %w[alice.one.example alice.two.example alice.three.example],
      )

      # Enforces max_per_user for non-staff
      post "/jtech-subdomains.json",
           params: {
             label: "alice2",
             record_type: "A",
             target: "93.184.216.34",
           }
      expect(response.status).to eq(422)

      # Another regular user cannot update or delete it
      sign_in(other_user)
      put "/jtech-subdomains/#{id}.json",
          params: {
            record_type: "CNAME",
            target: "alice.github.io",
          }
      expect(response.status).to eq(403)
      delete "/jtech-subdomains/#{id}.json"
      expect(response.status).to eq(403)

      # Owner can update
      u1 = stub_cf_update("z1", "r1")
      u2 = stub_cf_update("z2", "r2")
      u3 = stub_cf_update("z3", "r3")
      sign_in(tl1_user)
      put "/jtech-subdomains/#{id}.json",
          params: {
            record_type: "CNAME",
            target: "alice.github.io",
          }
      expect(response.status).to eq(200)
      expect(u1).to have_been_requested
      expect(u2).to have_been_requested
      expect(u3).to have_been_requested

      # Staff can revoke
      d1 = stub_cf_delete("z1", "r1")
      d2 = stub_cf_delete("z2", "r2")
      d3 = stub_cf_delete("z3", "r3")
      sign_in(admin)
      delete "/jtech-subdomains/#{id}.json"
      expect(response.status).to eq(200)
      expect(d1).to have_been_requested
      expect(d2).to have_been_requested
      expect(d3).to have_been_requested
      expect(DiscourseMemberSubdomains::Subdomain.count).to eq(0)
    end

    it "rolls back earlier DNS records if a later domain fails" do
      stub_cf_create("z1", "r1")
      stub_request(:post, "https://api.cloudflare.com/client/v4/zones/z2/dns_records").to_return(
        status: 500,
        body: { success: false, errors: [{ message: "boom" }] }.to_json,
        headers: {
          "Content-Type" => "application/json",
        },
      )
      rollback = stub_cf_delete("z1", "r1")

      sign_in(tl1_user)
      post "/jtech-subdomains.json",
           params: {
             label: "alice",
             record_type: "A",
             target: "93.184.216.34",
           }
      expect(response.status).to eq(502)
      expect(rollback).to have_been_requested
      expect(DiscourseMemberSubdomains::Subdomain.count).to eq(0)
    end

    it "shows only the primary domain when only_show_primary_domain is enabled while still mirroring to all domains" do
      SiteSetting.member_subdomains_only_show_primary_domain = true
      c1 = stub_cf_create("z1", "r1")
      c2 = stub_cf_create("z2", "r2")
      c3 = stub_cf_create("z3", "r3")

      sign_in(tl1_user)
      post "/jtech-subdomains.json",
           params: {
             label: "alice",
             record_type: "A",
             target: "93.184.216.34",
           }
      expect(response.status).to eq(201)
      expect(c1).to have_been_requested
      expect(c2).to have_been_requested
      expect(c3).to have_been_requested
      expect(response.parsed_body.dig("subdomain", "fqdns")).to eq(["alice.one.example"])

      get "/jtech-subdomains.json"
      expect(response.status).to eq(200)
      expect(response.parsed_body["domains"]).to eq(["one.example"])
      expect(response.parsed_body["subdomains"].first["fqdns"]).to eq(["alice.one.example"])
    end
  end

  describe "revocation on suspend" do
    it "deletes a suspended user's subdomains via job" do
      subdomain =
        DiscourseMemberSubdomains::Subdomain.create!(
          user: tl1_user,
          label: "alice",
          record_type: "A",
          target: "93.184.216.34",
          provider_records: {
            "one.example" => "r1",
            "two.example" => "r2",
            "three.example" => "r3",
          },
        )
      tl1_user.update!(suspended_at: Time.zone.now, suspended_till: 1.week.from_now)

      d1 = stub_cf_delete("z1", "r1")
      d2 = stub_cf_delete("z2", "r2")
      d3 = stub_cf_delete("z3", "r3")

      Jobs::MemberSubdomainsRevokeUser.new.execute(user_id: tl1_user.id)

      expect(d1).to have_been_requested
      expect(d2).to have_been_requested
      expect(d3).to have_been_requested
      expect(DiscourseMemberSubdomains::Subdomain.exists?(subdomain.id)).to eq(false)
    end
  end
end
