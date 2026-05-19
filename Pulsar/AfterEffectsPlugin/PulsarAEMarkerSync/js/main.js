(function () {
    "use strict";

    var fs = require("fs");
    var path = require("path");
    var os = require("os");
    var childProcess = require("child_process");
    var cs = new CSInterface();
    var syncPath = path.join(os.homedir(), "Documents", "Pulsar", "After Effects Sync", "pulsar-sync.json");
    var syncFolder = path.dirname(syncPath);
    var heartbeatPath = path.join(syncFolder, "ae-plugin-heartbeat.json");
    var lastGeneratedAt = "";
    var autoTimer = null;
    var heartbeatTimer = null;

    var markerCount = document.getElementById("markerCount");
    var targetLabel = document.getElementById("targetLabel");
    var syncPathLabel = document.getElementById("syncPath");
    var sourceName = document.getElementById("sourceName");
    var generatedAt = document.getElementById("generatedAt");
    var statusText = document.getElementById("statusText");
    var applyButton = document.getElementById("applyButton");
    var refreshButton = document.getElementById("refreshButton");
    var openFolderButton = document.getElementById("openFolderButton");
    var autoApplyToggle = document.getElementById("autoApplyToggle");

    syncPathLabel.textContent = syncPath;
    applyButton.disabled = true;

    refreshButton.addEventListener("click", refresh);
    applyButton.addEventListener("click", applyMarkers);
    openFolderButton.addEventListener("click", revealSyncFolder);
    autoApplyToggle.addEventListener("change", updateAutoApply);

    autoApplyToggle.checked = true;
    updateAutoApply();

    refresh();
    startHeartbeat();

    function refresh() {
        var payload = readPayload();
        renderPayload(payload);
    }

    function updateAutoApply() {
        if (autoTimer) {
            clearInterval(autoTimer);
            autoTimer = null;
        }

        if (autoApplyToggle.checked) {
            autoTimer = setInterval(function () {
                var payload = readPayload(true);
                if (payload && payload.generatedAt && payload.generatedAt !== lastGeneratedAt) {
                    renderPayload(payload);
                    applyMarkers();
                }
            }, 900);
        }
    }

    function readPayload(silent) {
        try {
            if (!fs.existsSync(syncPath)) {
                if (!silent) {
                    setStatus("No sync file yet. Press Sync in Pulsar first.");
                }
                return null;
            }

            return JSON.parse(fs.readFileSync(syncPath, "utf8"));
        } catch (error) {
            if (!silent) {
                setStatus("Could not read sync file: " + error.message);
            }
            return null;
        }
    }

    function renderPayload(payload) {
        if (!payload) {
            markerCount.textContent = "0";
            targetLabel.textContent = "-";
            sourceName.textContent = "No Pulsar sync package loaded.";
            generatedAt.textContent = "-";
            applyButton.disabled = true;
            return;
        }

        var settings = payload.settings || {};
        var destination = destinationTitle(settings.markerDestination);
        var comp = settings.compositionSelection === "compositionName"
            ? settings.compositionName || "Named Comp"
            : "Active Comp";

        markerCount.textContent = String((payload.markers || []).length);
        targetLabel.textContent = destination;
        sourceName.textContent = payload.sourceName || "Pulsar Audio";
        generatedAt.textContent = payload.generatedAt || "-";
        applyButton.disabled = !(payload.markers && payload.markers.length);
        lastGeneratedAt = payload.generatedAt || "";
        setStatus("Loaded " + markerCount.textContent + " markers for " + comp + ".");
    }

    function destinationTitle(destination) {
        if (destination === "composition") {
            return "Comp";
        }
        if (destination === "namedLayer") {
            return "Layer";
        }
        return "Null";
    }

    function applyMarkers() {
        if (!fs.existsSync(syncPath)) {
            setStatus("No sync file to apply.");
            return;
        }

        applyButton.disabled = true;
        setStatus("Applying markers in After Effects...");
        cs.evalScript("PulsarSync.applyFile(" + quote(syncPath) + ")", function (result) {
            applyButton.disabled = false;

            if (result && result.indexOf("OK|") === 0) {
                setStatus(result.substring(3));
                refresh();
                return;
            }

            setStatus(result ? result.replace(/^ERROR\|/, "") : "After Effects did not return a result.");
        });
    }

    function revealSyncFolder() {
        if (!fs.existsSync(syncFolder)) {
            fs.mkdirSync(syncFolder, { recursive: true });
        }

        childProcess.execFile("open", [syncFolder]);
    }

    function startHeartbeat() {
        writeHeartbeat();
        heartbeatTimer = setInterval(writeHeartbeat, 1000);
        window.addEventListener("beforeunload", function () {
            if (heartbeatTimer) {
                clearInterval(heartbeatTimer);
            }
        });
    }

    function writeHeartbeat() {
        try {
            if (!fs.existsSync(syncFolder)) {
                fs.mkdirSync(syncFolder, { recursive: true });
            }
            fs.writeFileSync(heartbeatPath, JSON.stringify({
                app: "Pulsar AE Marker Sync",
                updatedAt: new Date().toISOString()
            }));
        } catch (error) {}
    }

    function quote(value) {
        return "'" + String(value).replace(/\\/g, "\\\\").replace(/'/g, "\\'") + "'";
    }

    function setStatus(message) {
        statusText.textContent = message;
    }
}());
