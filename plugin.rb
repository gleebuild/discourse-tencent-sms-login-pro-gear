# frozen_string_literal: true
# name: discourse-tencent-sms-login
# about: Phone number login via Tencent Cloud SMS, with WooCommerce SSO and WeChat openid binding
# version: 0.2.2
# authors: GleeBuild + ChatGPT

enabled_site_setting :tencent_sms_enabled

after_initialize do
  module ::TencentSmsLogin
    PLUGIN_NAME = "discourse-tencent-sms-login"
  end

  Discourse::Application.routes.append do
    post "/tencent-sms/send" => "tencent_sms#send_code"
    post "/tencent-sms/verify" => "tencent_sms#verify_code"
    post "/tencent-sms/login" => "tencent_sms#login"
    post "/tencent-sms/wordpress-sso" => "tencent_sms#wordpress_sso"
    get  "/tencent-sms/wechat-openid-callback" => "tencent_sms#wechat_openid_callback"

    # Admin routes for Settings button
    get  "/admin/plugins/tencent-sms" => "admin/plugins#index", :constraints => StaffConstraint.new
    get  "/admin/plugins/tencent-sms/settings" => "tencent_sms_admin#settings_redirect", :constraints => StaffConstraint.new
  end

  class ::TencentSmsAdminController < ::Admin::AdminController
    def settings_redirect
      redirect_to "/admin/site_settings/category/plugins?filter=tencent_sms"
    end
  end

  require_dependency "application_controller"

  class ::TencentSmsController < ::ApplicationController
    requires_plugin ::TencentSmsLogin::PLUGIN_NAME
    skip_before_action :verify_authenticity_token, only: [:send_code, :verify_code, :login, :wordpress_sso, :wechat_openid_callback]
    before_action :ensure_enabled

    def ensure_enabled
      raise Discourse::NotFound unless SiteSetting.tencent_sms_enabled
    end

    def send_code
      phone = params.require(:phone)
      raise Discourse::InvalidParameters unless phone.present?
      normalized = phone.to_s.strip

      rate_key = "tencent_sms_rate_#{request.remote_ip}"
      if Discourse.redis.incr(rate_key) == 1
        Discourse.redis.expire(rate_key, 3600)
      end
      if Discourse.redis.get(rate_key).to_i > 50
        render_json_error I18n.t("tencent_sms.errors.too_many_requests"), status: 429
        return
      end

      code = "%06d" % rand(0..999999)
      Discourse.cache.write("tencent_sms_code:#{normalized}", code, expires_in: 10.minutes)

      if SiteSetting.tencent_sms_debug_mode
        Rails.logger.warn("[tencent-sms] DEBUG mode: code for #{normalized} -> #{code}")
        render_json_dump(success: true, debug_code: code)
        return
      end

      client = ::TencentSmsClient.new(
        secret_id: SiteSetting.tencent_sms_secret_id,
        secret_key: SiteSetting.tencent_sms_secret_key,
        region: SiteSetting.tencent_sms_region,
        sdk_app_id: SiteSetting.tencent_sms_sdk_app_id,
        sign_name: SiteSetting.tencent_sms_sign_name,
        template_id: SiteSetting.tencent_sms_template_id
      )
      ok, err, resp = client.send(normalized, code)
      if ok
        render_json_dump(success: true)
      else
        Rails.logger.error("[tencent-sms] send failed: #{err} resp=#{resp}")
        render_json_error err || "send_failed", status: 500
      end
    end

    def verify_code
      phone = params.require(:phone)
      code = params.require(:code)
      cached = Discourse.cache.read("tencent_sms_code:#{phone}")
      if cached && ActiveSupport::SecurityUtils.secure_compare(cached, code)
        render_json_dump(valid: true)
      else
        render_json_dump(valid: false)
      end
    end

    def login
      phone = params.require(:phone)
      code = params.require(:code)
      cached = Discourse.cache.read("tencent_sms_code:#{phone}")
      unless cached && ActiveSupport::SecurityUtils.secure_compare(cached, code)
        render_json_error I18n.t("tencent_sms.errors.code_invalid"), status: 400
        return
      end

      normalized = phone.gsub(/\s+/, "")
      user = UserCustomField.where(name: "phone").where(value: normalized).first&.user
      if user.blank?
        username = UserNameSuggester.suggest("u#{normalized.gsub(/\D/, "")}")
        email = "phone+#{SecureRandom.hex(6)}@local.invalid"
        user = User.new(username: username, email: email, active: true)
        user.password = SecureRandom.hex(16)
        if user.save
          user.custom_fields["phone"] = normalized
          user.save_custom_fields(true)
        else
          render_json_error user.errors.full_messages.join(", ")
          return
        end
      end

      log_on_user(user)
      render_json_dump(success: true, user_id: user.id, username: user.username)
    end

    def wordpress_sso
      return render_json_error("disabled") unless SiteSetting.tencent_sms_wordpress_sso_url.present?
      raise Discourse::InvalidParameters unless current_user

      payload = {
        user_id: current_user.id,
        username: current_user.username,
        email: current_user.email,
        timestamp: Time.now.to_i
      }
      json = payload.to_json
      signature = OpenSSL::HMAC.hexdigest("SHA256", SiteSetting.tencent_sms_wordpress_sso_secret, json)
      payload_b64 = Base64.strict_encode64(json)
      render_json_dump(success: true, url: SiteSetting.tencent_sms_wordpress_sso_url, payload_b64: payload_b64, signature: signature)
    end

    def wechat_openid_callback
      if current_user
        openid = params[:openid]
        if openid.present?
          current_user.custom_fields["wechat_openid"] = openid
          current_user.save_custom_fields(true)
        end
      end
      redirect_to "/"
    end
  end

  require_relative "lib/tencent_sms_client"
end
