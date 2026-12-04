# frozen_string_literal: true

require "json"

module ::DiscourseMemberSubdomains
  module AiReviewer
    SYSTEM_PROMPT = <<~PROMPT.strip
      You review subdomain requests for a community tech forum.
      Approve almost all normal personal names, handles, project names, hobbies, tech tools, and ordinary websites.
      ONLY reject if the subdomain label or target is clearly:
      1. Profanity, slurs, hate speech, or sexually explicit / NSFW wording.
      2. Impersonating an official service, bank, login page, government agency, or well-known brand for phishing or scams (for example: paypal-login, apple-verify, bankofamerica, official-support).
      3. Obviously pointing to a known scam, phishing, malware, or adult domain.

      Do NOT be paranoid: creative handles, tech/dev/modding terms, personal sites, GitHub Pages, Vercel, Cloudflare Pages, or normal IP addresses are all ALLOWED.

      Respond with ONLY valid JSON: {"allowed": true} or {"allowed": false, "reason": "short plain reason"}.
    PROMPT

    def self.available?
      return false unless SiteSetting.member_subdomains_ai_review_enabled
      return false unless defined?(::DiscourseAi::Completions::Llm) && defined?(::LlmModel)
      unless SiteSetting.respond_to?(:discourse_ai_enabled) && SiteSetting.discourse_ai_enabled
        return false
      end

      llm_model.present?
    end

    def self.llm_model
      return nil unless defined?(::LlmModel)

      configured_id = SiteSetting.member_subdomains_ai_llm_model_id.to_i
      if configured_id > 0
        ::LlmModel.find_by(id: configured_id)
      else
        default_id =
          SiteSetting.respond_to?(:ai_default_llm_model) ? SiteSetting.ai_default_llm_model.to_i : 0
        (default_id > 0 && ::LlmModel.find_by(id: default_id)) || ::LlmModel.order(:id).first
      end
    end

    def self.check!(user:, label:, record_type:, target:)
      return :skipped if user&.staff?
      return :skipped unless available?

      model = llm_model
      return :skipped unless model

      prompt =
        ::DiscourseAi::Completions::Prompt.new(
          SYSTEM_PROMPT,
          messages: [
            {
              type: :user,
              content:
                "Subdomain label: #{label}\nRecord type: #{record_type}\nTarget: #{target}\nForum host: #{Discourse.current_hostname}",
            },
          ],
        )

      raw =
        ::DiscourseAi::Completions::Llm.proxy(model).generate(
          prompt,
          user: user || Discourse.system_user,
          temperature: 0,
          max_tokens: 120,
          feature_name: "member_subdomains_review",
        )

      verdict = parse_verdict(raw)
      return :allowed if verdict.nil? || verdict["allowed"] != false

      reason = verdict["reason"].to_s.strip.presence || "Not allowed by safety review."
      raise ValidationError, "Subdomain rejected: #{reason}"
    rescue ValidationError
      raise
    rescue StandardError => e
      # Fail open so an upstream LLM outage never blocks legitimate members.
      Rails.logger.warn("#{LOG_TAG} AI review skipped due to error: #{e.class}: #{e.message}")
      :skipped
    end

    def self.parse_verdict(raw)
      text = raw.to_s.strip
      return nil if text.empty?

      json_str = text[/\{.*\}/m]
      return nil unless json_str

      parsed = JSON.parse(json_str)
      parsed.is_a?(Hash) ? parsed : nil
    rescue JSON::ParserError
      nil
    end
  end
end
