"use strict";
"require view";
"require form";
"require fs";
"require ui";

return view.extend({
  handleSave: null,
  handleSaveApply: null,
  handleReset: null,

  load: function() {
    return Promise.all([
      fs.read("/tmp/run/netshift-happ-adapter/status").catch(function() {
        return "last_update=never\n";
      }),
      fs.read("/tmp/run/netshift-happ-adapter/settings.json").then(function(data) {
        return JSON.parse(data);
      }).catch(function() {
        return {
          settings: {
            enabled: "1",
            provider_mode: "excash",
            user_agent: "Happ/1.0",
            min_nodes: "1",
            gemini_only: "0",
            dino_youtube_no_ads_only: "0",
            source_configured: "0"
          }
        };
      })
    ]);
  },

  render: function(data) {
    var status = data[0] ? data[0].trim() : "last_update=unknown";
    var settings = data[1] && data[1].settings ? data[1].settings : {};
    var m = new form.JSONMap({ settings: settings }, _("Happ Adapter"), _("Local adapter that converts provider subscriptions into a private loopback-only NetShift feed. LuCI only receives a non-secret settings snapshot; paste a new subscription URL below only when you want to replace it."));
    var s = m.section(form.NamedSection, "settings", "settings", _("Adapter settings"));
    s.addremove = false;
    s.anonymous = true;

    var st = s.option(form.DummyValue, "_status", _("Current status"));
    st.rawhtml = true;
    st.cfgvalue = function() {
      return "<pre style=\"white-space:pre-wrap;max-width:900px\">" + status.replace(/[&<>]/g, function(c) { return {"&":"&amp;","<":"&lt;",">":"&gt;"}[c]; }) + "</pre>";
    };

    var run = s.option(form.Button, "_run", _("Run now"));
    run.inputtitle = _("Refresh adapter and NetShift subscription");
    run.inputstyle = "apply";
    run.onclick = function() {
      ui.showModal(_("Happ Adapter"), [ E("p", {}, _("Refreshing the private feed and NetShift subscription...")) ]);
      return fs.exec("/usr/lib/netshift-happ-adapter.sh", ["refresh"]).then(function(adapterRes) {
        return fs.read("/tmp/run/netshift-happ-adapter/status").catch(function() {
          return "last_update=unknown\n";
        }).then(function(statusText) {
          ui.showModal(_("Happ Adapter"), [
            E("p", {}, adapterRes.code === 0 ? _("Refresh finished successfully.") : _("Refresh stopped after an error; the candidate feed was not committed.")),
            E("pre", { style: "white-space:pre-wrap;max-width:900px" }, statusText)
          ]);
        });
      }).catch(function(e) {
        ui.addNotification(null, E("p", {}, e.message || e), "error");
      });
    };

    var source = s.option(form.Value, "_new_source_url", _("New source URL"));
    source.password = true;
    source.rmempty = true;
    source.placeholder = _("Paste a new subscription URL here, then Save & Apply");
    source.cfgvalue = function() { return ""; };

    var saved = s.option(form.DummyValue, "_source_url", _("Saved source URL"));
    saved.cfgvalue = function() {
      return settings.source_configured === "1" ? _("Saved, hidden for security") : _("Not configured");
    };

    var enabled = s.option(form.Flag, "enabled", _("Enabled"));
    enabled.default = "1";

    var provider = s.option(form.ListValue, "provider_mode", _("Provider"));
    provider.value("excash", _("exCash"));
    provider.value("phantomflow", _("PhantomFlow"));
    provider.value("dino", _("DINO"));
    provider.default = "excash";
    provider.description = _("Select how the source subscription should be interpreted. DINO keeps only VLESS nodes. Generated credentials remain in private storage and are served only on 127.0.0.1:9080.");

    var gemini = s.option(form.Flag, "gemini_only", _("Gemini-compatible nodes only"));
    gemini.default = "0";
    gemini.description = _("Keep VLESS Reality TCP nodes that match the Gemini-working pattern, while excluding known bad exit IPs. This does not enable risky unsupported transports like XHTTP or Hysteria.");

    var youtube = s.option(form.Flag, "dino_youtube_no_ads_only", _("YouTube ad-free nodes only"));
    youtube.default = "0";
    youtube.depends("provider_mode", "dino");
    youtube.description = _("DINO only: keep nodes whose original Happ name contains 'YT без рекламы'. LTE bypass groups remain excluded. The minimum-node safety threshold is reduced to 1 while this intentionally small subset is enabled.");

    var ua = s.option(form.Value, "user_agent", _("User-Agent"));
    ua.placeholder = "Happ/1.0";

    var min = s.option(form.Value, "min_nodes", _("Minimum nodes"));
    min.datatype = "uinteger";
    min.placeholder = "5";
    min.validate = function(section_id, value) {
      var parsed = Number(value);
      return Number.isInteger(parsed) && parsed >= 1 && parsed <= 10000 ? true : _("Enter a value from 1 to 10000.");
    };

    var feed = s.option(form.DummyValue, "_feed_url", _("Private feed URL"));
    feed.cfgvalue = function() { return "http://127.0.0.1:9080/main-clean.json"; };

    var save = s.option(form.Button, "_save", _("Save settings"));
    save.inputtitle = _("Save secure settings");
    save.inputstyle = "apply";
    save.onclick = function() {
      return m.parse().then(function() {
        var payload = {
          enabled: m.data.get("json", "settings", "enabled") || "0",
          provider_mode: m.data.get("json", "settings", "provider_mode") || "excash",
          user_agent: m.data.get("json", "settings", "user_agent") || "Happ/1.0",
          min_nodes: m.data.get("json", "settings", "min_nodes") || "1",
          gemini_only: m.data.get("json", "settings", "gemini_only") || "0",
          dino_youtube_no_ads_only: m.data.get("json", "settings", "dino_youtube_no_ads_only") || "0",
          source_url: m.data.get("json", "settings", "_new_source_url") || ""
        };

        return fs.write("/etc/netshift-happ-adapter/settings.json.pending", JSON.stringify(payload) + "\n", 384);
      }).then(function() {
        return fs.exec("/usr/lib/netshift-happ-adapter.sh", ["save-settings"]);
      }).then(function(res) {
        if (res.code !== 0)
          return Promise.reject(new Error(_("Settings were rejected. Check the URL and field values.")));

        m.data.unset("json", "settings", "_new_source_url");
        ui.addNotification(null, E("p", {}, _("Settings saved securely.")), "info");
        return m.reset();
      }).catch(function(e) {
        ui.addNotification(null, E("p", {}, e.message || e), "error");
      });
    };

    return m.render();
  }
});
