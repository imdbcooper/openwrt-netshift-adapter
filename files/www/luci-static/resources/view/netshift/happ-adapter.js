"use strict";
"require view";
"require form";
"require fs";
"require ui";
"require uci";

return view.extend({
  load: function() {
    return Promise.all([
      fs.exec("/usr/lib/netshift-happ-adapter.sh", ["status"]).catch(function(e) {
        return { stdout: "last_update=unknown\nerror=" + (e.message || e) };
      })
    ]);
  },

  render: function(data) {
    var status = data[0] && data[0].stdout ? data[0].stdout.trim() : "last_update=unknown";
    var m = new form.Map("netshift_happ_adapter", _("Happ Adapter"), _("Local adapter that converts provider subscriptions into the clean NetShift subscription. The saved private subscription URL is not shown; paste a new URL below only when you want to replace it."));
    var s = m.section(form.NamedSection, "main", "adapter", _("Adapter settings"));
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
      ui.showModal(_("Happ Adapter"), [ E("p", {}, _("Refreshing adapter and NetShift subscription...")) ]);
      return fs.exec("/usr/lib/netshift-happ-adapter.sh", []).then(function(adapterRes) {
        return fs.exec("/usr/bin/netshift", ["subscription_update"]).then(function(netshiftRes) {
          return fs.exec("/usr/lib/netshift-happ-adapter.sh", ["status"]).then(function(statusRes) {
            ui.showModal(_("Happ Adapter"), [
              E("p", {}, adapterRes.code === 0 && netshiftRes.code === 0 ? _("Refresh finished successfully.") : _("Refresh command returned an error.")),
              E("pre", { style: "white-space:pre-wrap;max-width:900px" }, statusRes.stdout || ""),
              E("pre", { style: "white-space:pre-wrap;max-width:900px" }, netshiftRes.stdout || netshiftRes.stderr || "")
            ]);
          });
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
    source.write = function(section_id, value) {
      value = (value || "").trim();
      if (value)
        uci.set("netshift_happ_adapter", section_id, "source_url", value);
    };

    var saved = s.option(form.DummyValue, "_source_url", _("Saved source URL"));
    saved.cfgvalue = function() { return _("Saved, hidden for security"); };

    var enabled = s.option(form.Flag, "enabled", _("Enabled"));
    enabled.default = "1";

    var provider = s.option(form.ListValue, "provider_mode", _("Provider"));
    provider.value("excash", _("exCash"));
    provider.value("phantomflow", _("PhantomFlow"));
    provider.default = "excash";
    provider.description = _("Select how the source subscription should be interpreted. The adapter name and output path stay unchanged.");

    var gemini = s.option(form.Flag, "gemini_only", _("Gemini-compatible nodes only"));
    gemini.default = "0";
    gemini.description = _("Keep VLESS Reality TCP nodes that match the Gemini-working pattern, while excluding known bad exit IPs. This does not enable risky unsupported transports like XHTTP or Hysteria.");

    var ua = s.option(form.Value, "user_agent", _("User-Agent"));
    ua.placeholder = "Happ/1.0";

    var min = s.option(form.Value, "min_nodes", _("Minimum nodes"));
    min.datatype = "uinteger";
    min.placeholder = "5";

    var out = s.option(form.Value, "output_path", _("Output path"));
    out.placeholder = "/www/netshift-happ/main-clean.json";

    var statusPath = s.option(form.Value, "status_path", _("Status path"));
    statusPath.placeholder = "/tmp/netshift-happ-adapter.status";

    var map = s.option(form.Value, "name_map_path", _("Country name map path"));
    map.placeholder = "/etc/netshift-happ-name-map.json";

    return m.render();
  }
});
