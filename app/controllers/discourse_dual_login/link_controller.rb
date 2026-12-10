# frozen_string_literal: true

module ::DiscourseDualLogin
  # Adds the paired account to this browser. This is core's own password login
  # (SessionController#create, inherited unchanged): its local-login check, IP
  # rate limits, password check, approval, suspension, IP blocks, two-factor and
  # security keys all run exactly as on /session. Only three things differ:
  #
  # - the account is always the partner from the admin's grant, whatever the
  #   client sends as `login`;
  # - core's final sign-in step (`login`) is replaced by the exchange, which
  #   keeps the current account as the other half of the link;
  # - core's log_on_user is refused anywhere outside that exchange, so a
  #   future core path in `create` that signs someone in fails closed.
  class LinkController < ::SessionController
    include DiscourseDualLogin::Exchange
    include DiscourseDualLogin::RenderErrors

    requires_plugin "jtech-tools"

    LINK_LIMIT_PER_HOUR = 10

    # Before every core callback, so nothing in core's `create` chain ever sees
    # a login name the client chose.
    prepend_before_action :dual_login_force_partner, only: :create
    before_action :dual_login_ensure_can_link, only: :create

    private

    def dual_login_force_partner
      raise Discourse::NotFound unless DiscourseDualLogin.enabled?
      raise Discourse::InvalidAccess if current_user.nil?
      ensure_dual_login_browser_session!

      partner_id = Grant.partner_id(current_user.id)
      raise Discourse::NotFound if partner_id.nil?

      @dual_login_partner = User.uncached { User.find_by(id: partner_id) }
      raise Discourse::NotFound if @dual_login_partner.nil?

      params[:login] = @dual_login_partner.username
    end

    # After core's check_local_login_allowed and IP limits. The partner's own
    # reason is never told to someone who hasn't passed its login yet.
    def dual_login_ensure_can_link
      RateLimiter.new(current_user, "jtech-dual-login-link", LINK_LIMIT_PER_HOUR, 1.hour).performed!

      raise Error.new(:local_logins_off) unless DiscourseDualLogin.local_logins?

      if (reason = Eligibility.reason(current_user))
        raise Error.new(:ineligible, username: current_user.username, reason: reason)
      end
      raise Error.new(:partner_unavailable) if Eligibility.reason(@dual_login_partner)

      link = Link.find_by(active_token_id: ensure_dual_login_browser_session!.id)
      raise Error.new(:already_linked) if link && dual_login_link_usable?(link)
    end

    # Core reaches this only after the partner's password, two-factor and every
    # other login check passed. It replaces core's sign-in step entirely.
    def login(user, passkey_login: false, second_factor_auth_result: nil, redirect_url: nil)
      raise Discourse::InvalidAccess if passkey_login || redirect_url

      # The partner was renamed and someone took the old name between the
      # forced login and core's lookup: answer as for a wrong password.
      return invalid_credentials if user.id != @dual_login_partner.id

      @dual_login_verified_user_id = user.id
      dual_login_link!(to_user_id: user.id)
      render json: success_json
    end

    # Core's version would tell the caller the account's email addresses and
    # remember it for re-sending the activation email.
    def not_activated(_user)
      render json: { error: I18n.t("dual_login.errors.partner_unavailable") }
    end

    def invalid_credentials
      dual_login_record_failure("password")
      super
    end

    def authenticate_second_factor(user)
      result = super
      if !result.ok && params[:second_factor_token].present?
        dual_login_record_failure("second_factor")
      end
      result
    end

    def dual_login_record_failure(reason)
      return if current_user.nil? || @dual_login_partner.nil?

      AuditLog.record!(
        "jtech_dual_login_link_failed",
        acting_user: current_user,
        target_user: @dual_login_partner,
        ip: request.remote_ip,
        reason: reason,
      )
    end
  end
end
