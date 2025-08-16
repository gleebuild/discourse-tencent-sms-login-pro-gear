import Controller from "@ember/controller";
import { action } from "@ember/object";
import { ajax } from "discourse/lib/ajax";
import { tracked } from "@glimmer/tracking";

export default class TencentLoginController extends Controller {
  @tracked phone = "";
  @tracked code = "";
  @tracked sent = false;
  @tracked message = "";
  @tracked busy = false;

  @action async sendCode() {
    this.busy = true;
    try {
      const r = await ajax("/tencent-sms/send", { type: "POST", data: { phone: this.phone } });
      this.sent = true;
      this.message = r.debug_code ? `DEBUG: ${r.debug_code}` : "验证码已发送";
    } catch (e) {
      this.message = e.jqXHR?.responseJSON?.errors?.join(", ") || "发送失败";
    } finally {
      this.busy = false;
    }
  }

  @action async login() {
    this.busy = true;
    try {
      const r = await ajax("/tencent-sms/login", { type: "POST", data: { phone: this.phone, code: this.code } });
      if (r.success) {
        // If WP SSO is configured, hop to WP first to set cookies, then come back
        try {
          const s = await ajax("/tencent-sms/wordpress-sso", { type: "POST" });
          if (s && s.success && s.url) {
            const back = encodeURIComponent(window.location.origin + "/");
            const u = `${s.url}?p=${encodeURIComponent(s.payload_b64)}&sig=${s.signature}&redirect=${back}`;
            window.location = u;
            return;
          }
        } catch (_e) {
          // ignore and just go home
        }
        window.location = "/";
      } else {
        this.message = "登录失败";
      }
    } catch (e) {
      this.message = e.jqXHR?.responseJSON?.errors?.join(", ") || "登录失败";
    } finally {
      this.busy = false;
    }
  }
}
