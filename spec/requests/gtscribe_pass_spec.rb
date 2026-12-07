# frozen_string_literal: true

RSpec.describe "gtscribe member passes" do
  fab!(:user)
  let(:secret) { "a secret shared with the relay" }

  before do
    SiteSetting.jtech_enabled = true
    SiteSetting.gtscribe_enabled = true
    SiteSetting.gtscribe_pass_secret = secret
  end

  it "gives a member a pass the relay can check" do
    sign_in(user)
    get "/gtscribe/pass.json"

    expect(response.status).to eq(200)
    expiry, signature = response.parsed_body["pass"].split(".")
    expect(expiry.to_i).to be_between(50.minutes.from_now.to_i, 61.minutes.from_now.to_i)
    expect(signature).to eq(OpenSSL::HMAC.hexdigest("SHA256", secret, "gtscribe-pass:#{expiry}"))
    expect(response.headers["Cache-Control"]).to eq("no-store")
  end

  it "gives no pass to someone not signed in" do
    get "/gtscribe/pass.json"
    expect(response.status).to eq(403)
  end

  it "gives no pass to a member outside the allowed groups" do
    SiteSetting.gtscribe_allowed_groups = Fabricate(:group).id.to_s
    sign_in(user)
    get "/gtscribe/pass.json"
    expect(response.status).to eq(404)
  end

  it "gives no pass while no secret is set" do
    SiteSetting.gtscribe_pass_secret = ""
    sign_in(user)
    get "/gtscribe/pass.json"
    expect(response.status).to eq(404)
  end
end
