# frozen_string_literal: true

require "rails_helper"

RSpec.describe DiscourseMemberSubdomains::AiReviewer do
  fab!(:user) { Fabricate(:user, trust_level: TrustLevel[1]) }
  fab!(:admin)

  before do
    SiteSetting.jtech_enabled = true
    SiteSetting.member_subdomains_enabled = true
    SiteSetting.member_subdomains_ai_review_enabled = true
  end

  it "skips review for staff" do
    expect(
      described_class.check!(
        user: admin,
        label: "anything",
        record_type: "A",
        target: "93.184.216.34",
      ),
    ).to eq(:skipped)
  end

  it "skips review when disabled" do
    SiteSetting.member_subdomains_ai_review_enabled = false
    expect(
      described_class.check!(
        user: user,
        label: "myproject",
        record_type: "A",
        target: "93.184.216.34",
      ),
    ).to eq(:skipped)
  end

  describe "with a stubbed LLM" do
    let(:fake_model) { Object.new }
    let(:fake_proxy) { instance_double("DiscourseAi::Completions::Llm") }

    # Discourse's Helpers#stub_const shadows RSpec's 2-arg stub_const.
    def rspec_stub_const(name, value)
      RSpec::Mocks::ExampleMethods.instance_method(:stub_const).bind_call(self, name, value)
    end

    before do
      rspec_stub_const("LlmModel", Class.new)
      rspec_stub_const(
        "DiscourseAi::Completions::Prompt",
        Class.new do
          def initialize(*)
          end
        end,
      )
      rspec_stub_const(
        "DiscourseAi::Completions::Llm",
        Class.new do
          def self.proxy(*)
          end
        end,
      )
      allow(described_class).to receive(:available?).and_return(true)
      allow(described_class).to receive(:llm_model).and_return(fake_model)
      allow(DiscourseAi::Completions::Llm).to receive(:proxy).with(fake_model).and_return(
        fake_proxy,
      )
    end

    it "allows clean subdomains" do
      allow(fake_proxy).to receive(:generate).and_return('{"allowed": true}')
      expect(
        described_class.check!(
          user: user,
          label: "flipphone-tools",
          record_type: "CNAME",
          target: "alice.github.io",
        ),
      ).to eq(:allowed)
    end

    it "rejects clearly abusive or phishing subdomains" do
      allow(fake_proxy).to receive(:generate).and_return(
        '{"allowed": false, "reason": "Impersonates a payment login page"}',
      )
      expect {
        described_class.check!(
          user: user,
          label: "paypal-login",
          record_type: "A",
          target: "93.184.216.34",
        )
      }.to raise_error(
        DiscourseMemberSubdomains::ValidationError,
        /Impersonates a payment login page/,
      )
    end

    it "fails open if the LLM raises an error" do
      allow(fake_proxy).to receive(:generate).and_raise(StandardError, "timeout")
      expect(
        described_class.check!(
          user: user,
          label: "myproject",
          record_type: "A",
          target: "93.184.216.34",
        ),
      ).to eq(:skipped)
    end
  end
end
