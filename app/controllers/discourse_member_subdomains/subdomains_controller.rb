# frozen_string_literal: true

module ::DiscourseMemberSubdomains
  class SubdomainsController < ::ApplicationController
    requires_plugin "jtech-tools"

    before_action :ensure_enabled
    before_action :ensure_logged_in, except: [:page]

    # Server-rendered Ember entry point for /subdomains
    def page
      render html: "", layout: true
    end

    def index
      if SiteSetting.member_subdomains_staff_only && !current_user.staff?
        raise Discourse::InvalidAccess.new("Subdomains are currently restricted to staff")
      end

      domains = DiscourseMemberSubdomains.visible_domains
      eligible = DiscourseMemberSubdomains.allowed?(current_user)
      mine =
        Subdomain.where(user_id: current_user.id).order(:label).map { |s| serialize(s, domains) }

      payload = {
        configured: DiscourseMemberSubdomains.configured?,
        staff_only: SiteSetting.member_subdomains_staff_only,
        eligible: eligible,
        is_staff: current_user.staff?,
        min_trust_level: SiteSetting.member_subdomains_min_trust_level,
        max_per_user: SiteSetting.member_subdomains_max_per_user,
        domains: domains.map(&:name),
        allowed_types: Validator::ALLOWED_TYPES,
        subdomains: mine,
      }

      if current_user.staff?
        all_rows = Subdomain.includes(:user).order(:label).limit(500)
        payload[:all_subdomains] = all_rows.map { |s| serialize(s, domains, include_owner: true) }
      end

      render_json_dump(payload)
    end

    def create
      ensure_eligible!
      enforce_write_rate_limit!

      subdomain =
        Manager.create!(
          user: current_user,
          label: params[:label],
          record_type: params[:record_type],
          target: params[:target],
        )

      render_json_dump(
        { subdomain: serialize(subdomain, DiscourseMemberSubdomains.visible_domains) },
        status: 201,
      )
    rescue ValidationError => e
      render_json_error(e.message, status: 422)
    rescue ProviderError => e
      render_json_error(e.message, status: 502)
    end

    def update
      ensure_eligible!
      enforce_write_rate_limit!
      subdomain = find_manageable_subdomain!

      Manager.update!(
        subdomain: subdomain,
        record_type: params[:record_type],
        target: params[:target],
        user: current_user,
      )

      render_json_dump(subdomain: serialize(subdomain, DiscourseMemberSubdomains.visible_domains))
    rescue ValidationError => e
      render_json_error(e.message, status: 422)
    rescue ProviderError => e
      render_json_error(e.message, status: 502)
    end

    def destroy
      subdomain = find_manageable_subdomain!
      ensure_eligible! unless current_user.staff?
      enforce_write_rate_limit!

      Manager.destroy!(subdomain: subdomain)
      render_json_dump(success: true)
    rescue ProviderError => e
      render_json_error(e.message, status: 502)
    end

    private

    def ensure_enabled
      raise Discourse::NotFound unless DiscourseMemberSubdomains.enabled?
    end

    def ensure_eligible!
      return if DiscourseMemberSubdomains.allowed?(current_user)

      raise Discourse::InvalidAccess.new("Not allowed to manage subdomains")
    end

    def enforce_write_rate_limit!
      limit = current_user.staff? ? 30 : 10
      RateLimiter.new(current_user, "member-subdomains-write", limit, 1.minute).performed!
    end

    def find_manageable_subdomain!
      subdomain = Subdomain.find_by(id: params[:id])
      raise Discourse::NotFound unless subdomain

      unless subdomain.user_id == current_user.id || current_user.staff?
        raise Discourse::InvalidAccess.new("Cannot manage another user's subdomain")
      end

      subdomain
    end

    def serialize(subdomain, domains, include_owner: false)
      data = {
        id: subdomain.id,
        label: subdomain.label,
        record_type: subdomain.record_type,
        target: subdomain.target,
        fqdns: subdomain.fqdns(domains),
        created_at: subdomain.created_at,
        updated_at: subdomain.updated_at,
      }
      if include_owner
        data[:user_id] = subdomain.user_id
        data[:username] = subdomain.user&.username
      end
      data
    end
  end
end
