# frozen_string_literal: true

module DiscourseDualLogin
  # Moves this browser's session from one account of a pair to the other.
  #
  # The browser only ever holds core's one `_t` cookie. The account not in use
  # is kept as a core UserAuthToken of its own whose secret is dropped as soon
  # as it is made, so nothing can sign a request in with it; the link row binds
  # it to the token the cookie presents. Every exchange issues brand-new tokens
  # on both sides and destroys the old ones, so nothing derived from an old
  # token (shared-session keys, fresh-login marks, push subscriptions) carries
  # over to the other account.
  #
  # Two entry points with no defaults. Only `dual_login_link!` can create a
  # link, and only after LinkController#login has recorded that core's own
  # login passed for exactly that account.
  module Exchange
    extend ActiveSupport::Concern

    private

    def dual_login_switch!(to_user_id:)
      perform_dual_login_exchange!(:switch, to_user_id)
    end

    def dual_login_link!(to_user_id:)
      perform_dual_login_exchange!(:link, to_user_id)
    end

    # Core's own test: nil for impersonation, API keys, user API keys and the
    # shared-session header, even when a cookie rides along.
    def ensure_dual_login_browser_session!
      if Discourse.current_user_provider.ancestors.exclude?(Auth::DefaultCurrentUserProvider)
        raise Discourse::InvalidAccess
      end
      raise Discourse::InvalidAccess if is_api? || is_user_api?

      token = Auth::SessionConfirmation.browser_token(request, current_user)
      raise Discourse::InvalidAccess if token.nil?
      token
    end

    def lock_dual_login_users!(ids)
      User.where(id: ids.uniq.sort).order(:id).lock.pluck(:id)
    end

    def log_on_user(user, opts = {}, replay_anonymous_action: false)
      raise Discourse::InvalidAccess unless @dual_login_exchanging
      super
    end

    def perform_dual_login_exchange!(mode, to_user_id)
      browser_token = ensure_dual_login_browser_session!
      from_id = current_user.id

      User.transaction do
        lock_dual_login_users!([from_id, to_user_id])

        with_authenticated_session do |identity|
          # For an anonymous-mode shadow session core yields the master.
          raise Discourse::InvalidAccess unless identity.id == from_id

          from_token =
            UserAuthToken.lock.find_by(
              id: browser_token.id,
              user_id: identity.id,
              impersonated_user_id: nil,
            )
          raise Discourse::InvalidAccess if from_token.nil?

          from = User.uncached { User.find(identity.id) }
          to = User.uncached { User.find_by(id: to_user_id) }
          DiscourseDualLogin.ensure_pair_usable!(from, to)

          if mode == :link
            unless is_a?(DiscourseDualLogin::LinkController) &&
                     @dual_login_verified_user_id.present? && @dual_login_verified_user_id == to.id
              raise Discourse::InvalidAccess
            end
          elsif ScreenedIpAddress.should_block?(request.remote_ip)
            raise Error.new(:ip_blocked)
          end

          link, old_dormant = dual_login_existing_link(mode, from_token, from, to)

          begin
            new_dormant =
              UserAuthToken.generate!(
                user_id: from.id,
                user_agent: request.user_agent,
                client_ip: request.remote_ip,
                path: request.path,
              )
            new_dormant.unhashed_auth_token = nil
            UserAuthToken.enforce_session_count_limit!(from.id)

            begin
              @dual_login_exchanging = true
              log_on_user(to)
            ensure
              @dual_login_exchanging = false
            end

            new_active = request.env[Auth::DefaultCurrentUserProvider::USER_TOKEN_KEY]
            raise Discourse::InvalidAccess if new_active.nil? || new_active.user_id != to.id

            # Core's log_on_user can promote an account; never let that through.
            raise Error.new(:partner_unavailable) if User.uncached { User.find(to.id) }.staff?

            now = Time.zone.now
            if mode == :switch
              # Core's session cap inside log_on_user can delete the old dormant
              # token, and with it this row; never commit a switch without it.
              changed =
                Link.where(
                  id: link.id,
                  active_token_id: from_token.id,
                  dormant_token_id: old_dormant.id,
                ).update_all(
                  active_token_id: new_active.id,
                  active_user_id: to.id,
                  dormant_token_id: new_dormant.id,
                  dormant_user_id: from.id,
                  switched_at: now,
                  updated_at: now,
                )
              raise Error.new(:not_linked) if changed != 1
            else
              Link.create!(
                active_token_id: new_active.id,
                active_user_id: to.id,
                dormant_token_id: new_dormant.id,
                dormant_user_id: from.id,
                linked_at: now,
              )
            end

            retire_dual_login_cookie!(from_token)
            from_token.destroy!
            old_dormant&.destroy!

            AuditLog.record!(
              mode == :switch ? "jtech_dual_login_switch" : "jtech_dual_login_link",
              acting_user: from,
              target_user: to,
              ip: request.remote_ip,
            )
          rescue StandardError
            # log_on_user already put `to` into this request; a rolled-back
            # exchange must leave nothing acting as anyone.
            [
              Auth::DefaultCurrentUserProvider::USER_TOKEN_KEY,
              Auth::DefaultCurrentUserProvider::BROWSER_LOGIN_ID,
              Auth::DefaultCurrentUserProvider::CURRENT_USER_KEY,
            ].each { |key| request.env.delete(key) }
            clear_current_user
            raise
          end
        end
      end
    end

    # Lock order is users → tokens → link, the same direction as core's
    # token deletes cascading to the link.
    def dual_login_existing_link(mode, from_token, from, to)
      candidate = Link.find_by(active_token_id: from_token.id)

      if mode == :link
        if candidate
          if dual_login_link_usable?(candidate)
            raise Error.new(:already_linked)
          else
            Ender.end_links!([candidate], reason: "expired")
          end
        end
        return nil, nil
      end

      raise Error.new(:not_linked) if candidate.nil? || candidate.active_user_id != from.id
      raise Error.new(:stale) if candidate.dormant_user_id != to.id

      old_dormant =
        UserAuthToken.unexpired.lock.find_by(
          id: candidate.dormant_token_id,
          user_id: to.id,
          impersonated_user_id: nil,
        )
      raise Error.new(:not_linked) if old_dormant.nil?

      link = Link.lock.find_by(id: candidate.id)
      if link.nil? || link.active_token_id != from_token.id ||
           link.dormant_token_id != old_dormant.id
        raise Error.new(:not_linked)
      end

      [link, old_dormant]
    end

    def dual_login_link_usable?(link)
      UserAuthToken.unexpired.where(id: link.dormant_token_id).exists?
    end

    # Core's anonymous-mode exchange writes the same mark: a late request with
    # the outgoing cookie is treated as signed out instead of deleting the new
    # cookie. It never authenticates anything. `send` on core's own key builder
    # rather than a copied string, so a rename fails the switch instead of
    # silently writing the wrong key.
    def retire_dual_login_cookie!(from_token)
      provider = current_user_provider
      ttl = Auth::DefaultCurrentUserProvider::REPLACED_COOKIE_TTL.to_i
      [from_token.auth_token, from_token.prev_auth_token].uniq.each do |hash|
        Discourse.redis.setex(provider.send(:replaced_cookie_key, hash), ttl, "1")
      end
    end
  end
end
