import { withPluginApi } from "discourse/lib/plugin-api";

export default {
  name: "tencent-sms-admin-gear",
  initialize() {
    withPluginApi("1.14.0", (api) => {
      // When on the plugins list, append a Settings button to our tile
      api.onPageChange((url) => {
        if (!url.includes("/admin/plugins")) return;

        // delay to allow list render
        requestAnimationFrame(() => {
          const tiles = document.querySelectorAll(".admin-plugins-list .plugins-list .plugin .title");
          tiles.forEach((titleEl) => {
            const name = titleEl?.textContent?.toLowerCase() || "";
            if (name.includes("tencent") && name.includes("sms")) {
              // Avoid duplicating the button
              if (titleEl.parentElement.querySelector(".tencent-sms-settings-btn")) return;
              const btn = document.createElement("a");
              btn.className = "tencent-sms-settings-btn btn btn-default";
              btn.href = "/admin/plugins/tencent-sms/settings";
              btn.innerText = "Settings";
              btn.style.marginLeft = "8px";
              titleEl.parentElement.appendChild(btn);
            }
          });
        });
      });
    });
  },
};
