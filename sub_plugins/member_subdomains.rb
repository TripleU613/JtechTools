# frozen_string_literal: true

# Jtech sub-plugin: Member subdomains — lets eligible members claim DNS-only
# (A, AAAA, CNAME) subdomains mirrored across one or more configured domains.
# Nothing is hardcoded: domains, provider credentials, reserved labels, and
# eligibility live in Site Settings.

register_asset "stylesheets/member-subdomains.scss"
register_svg_icon "globe"

module ::DiscourseMemberSubdomains
  LOG_TAG = "[jtech-tools member-subdomains]"
  DomainConfig = Struct.new(:name, :zone_id, keyword_init: true)

  class Error < StandardError
  end

  class ValidationError < Error
  end

  class ProviderError < Error
  end

  def self.enabled?
    SiteSetting.jtech_enabled && SiteSetting.member_subdomains_enabled
  end

  def self.domains
    raw = SiteSetting.member_subdomains_domains.to_s
    entries = raw.split("|").map(&:strip).reject(&:empty?)
    seen = {}
    entries.filter_map do |entry|
      domain_part, zone_part = entry.split("=", 2)
      name = domain_part.to_s.strip.downcase.sub(/\A\.+/, "").sub(/\.+\z/, "")
      zone_id = zone_part.to_s.strip.presence
      next if name.empty? || seen[name]
      seen[name] = true
      DomainConfig.new(name: name, zone_id: zone_id)
    end
  end

  def self.visible_domains
    all = domains
    SiteSetting.member_subdomains_only_show_primary_domain ? all.first(1) : all
  end

  def self.configured?
    return false unless enabled?
    return false if domains.empty?

    case SiteSetting.member_subdomains_provider
    when "cloudflare"
      SiteSetting.member_subdomains_cloudflare_api_token.present? &&
        domains.all? { |d| d.zone_id.present? }
    when "powerdns"
      SiteSetting.member_subdomains_powerdns_url.present? &&
        SiteSetting.member_subdomains_powerdns_api_key.present?
    else
      false
    end
  end

  def self.allowed?(user)
    return false if user.nil?
    return false if !user.active || user.staged || user.suspended? || user.silenced?
    return true if user.staff?
    return false if SiteSetting.member_subdomains_staff_only

    user.trust_level >= SiteSetting.member_subdomains_min_trust_level
  end

  def self.reserved_names
    SiteSetting
      .member_subdomains_reserved_names
      .to_s
      .split("|")
      .filter_map do |s|
        clean = s.strip.downcase
        clean unless clean.empty?
      end
  end

  def self.blocked_targets
    SiteSetting
      .member_subdomains_blocked_targets
      .to_s
      .split("|")
      .filter_map do |s|
        clean = s.strip.downcase
        clean unless clean.empty?
      end
  end

  def self.provider
    case SiteSetting.member_subdomains_provider
    when "cloudflare"
      Providers::Cloudflare.new(api_token: SiteSetting.member_subdomains_cloudflare_api_token)
    when "powerdns"
      Providers::Powerdns.new(
        base_url: SiteSetting.member_subdomains_powerdns_url,
        api_key: SiteSetting.member_subdomains_powerdns_api_key,
      )
    else
      raise ProviderError, "Unknown DNS provider: #{SiteSetting.member_subdomains_provider}"
    end
  end
end

require_relative "../lib/discourse_member_subdomains/validator"
require_relative "../lib/discourse_member_subdomains/ai_reviewer"
require_relative "../lib/discourse_member_subdomains/providers/cloudflare"
require_relative "../lib/discourse_member_subdomains/providers/powerdns"
require_relative "../lib/discourse_member_subdomains/manager"

after_initialize do
  %i[user_suspended user_silenced].each do |event|
    on(event) do |payload|
      next unless DiscourseMemberSubdomains.enabled?
      next unless SiteSetting.member_subdomains_revoke_on_suspend

      user = payload.is_a?(Hash) ? payload[:user] : payload
      next unless user.is_a?(User)

      Jobs.enqueue(:member_subdomains_revoke_user, user_id: user.id)
    end
  end
end
