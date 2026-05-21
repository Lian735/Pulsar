var PulsarSync = PulsarSync || {};

(function () {
    function readFile(filePath) {
        var file = new File(filePath);
        if (!file.exists) {
            throw new Error("Sync file does not exist: " + filePath);
        }

        file.encoding = "UTF-8";
        if (!file.open("r")) {
            throw new Error("Could not open sync file.");
        }

        var text = file.read();
        file.close();
        return text;
    }

    function parseJsonPayload(text) {
        var normalized = String(text || "").replace(/^\uFEFF/, "");

        if (typeof JSON !== "undefined" && JSON.parse) {
            return JSON.parse(normalized);
        }

        // Older ExtendScript engines used by After Effects may not expose JSON.
        // Pulsar owns this local sync file, so eval is an AE-only compatibility path.
        return eval("(" + normalized + ")");
    }

    function findNamedComp(name) {
        if (!app.project || !name) {
            return null;
        }

        for (var i = 1; i <= app.project.numItems; i += 1) {
            var item = app.project.item(i);
            if (item instanceof CompItem && item.name === name) {
                return item;
            }
        }

        return null;
    }

    function resolveComp(settings) {
        if (settings.compositionSelection === "compositionName") {
            return findNamedComp(settings.compositionName);
        }

        if (app.project && app.project.activeItem instanceof CompItem) {
            return app.project.activeItem;
        }

        return null;
    }

    function markerPropertyForComp(comp) {
        return comp.markerProperty || comp.property("Marker");
    }

    function markerPropertyForLayer(layer) {
        return layer.property("Marker") || layer.property("ADBE Marker");
    }

    function findLayer(comp, name) {
        if (!name) {
            return null;
        }

        for (var i = 1; i <= comp.numLayers; i += 1) {
            if (comp.layer(i).name === name) {
                return comp.layer(i);
            }
        }

        return null;
    }

    function findProjectFootageByPath(filePath) {
        if (!app.project || !filePath) {
            return null;
        }

        for (var i = 1; i <= app.project.numItems; i += 1) {
            var item = app.project.item(i);
            if (item instanceof FootageItem && item.file && item.file.fsName === filePath) {
                return item;
            }
        }

        return null;
    }

    function importAudioFootage(filePath) {
        var file = new File(filePath);
        var footage;

        if (!file.exists) {
            throw new Error("Preview audio file does not exist: " + filePath);
        }

        footage = findProjectFootageByPath(file.fsName);
        if (footage) {
            try {
                footage.replace(file);
            } catch (error) {}
            return footage;
        }

        return app.project.importFile(new ImportOptions(file));
    }

    function removeLayerByName(comp, name) {
        var layer;

        for (var i = comp.numLayers; i >= 1; i -= 1) {
            layer = comp.layer(i);
            if (layer.name === name) {
                layer.remove();
            }
        }
    }

    function syncPreviewAudio(comp, payload, settings) {
        var audioPath = payload.audioFilePath;
        var layerName = settings.audioLayerName || "Pulsar Preview Audio";
        var audioOffset = Number(settings.frameOffset) || 0;
        var existingLayer = findLayer(comp, layerName);
        var footage;
        var layer;

        if (!settings.addPreviewAudioToComp || !audioPath) {
            return false;
        }

        if (settings.replaceExistingPreviewAudio && existingLayer) {
            removeLayerByName(comp, layerName);
            existingLayer = null;
        }

        if (existingLayer) {
            footage = importAudioFootage(audioPath);
            if (existingLayer.source !== footage) {
                existingLayer.replaceSource(footage, false);
            }
            existingLayer.startTime = audioOffset;
            existingLayer.inPoint = Math.max(0, audioOffset);
            existingLayer.outPoint = Math.min(comp.duration, audioOffset + (footage.duration || comp.duration));
            return true;
        }

        footage = importAudioFootage(audioPath);
        layer = comp.layers.add(footage);
        layer.name = layerName;
        layer.startTime = audioOffset;
        layer.inPoint = Math.max(0, audioOffset);
        layer.outPoint = Math.min(comp.duration, audioOffset + (footage.duration || comp.duration));
        layer.moveToEnd();
        return true;
    }

    function resolveMarkerProperty(comp, settings) {
        var destination = settings.markerDestination;
        var layerName = settings.layerName || "Pulsar Beat Markers";
        var layer;

        if (destination === "composition") {
            return markerPropertyForComp(comp);
        }

        layer = findLayer(comp, layerName);

        if (!layer && destination === "nullLayer") {
            layer = comp.layers.addNull(comp.duration);
            layer.name = layerName;
            layer.enabled = false;
            layer.guideLayer = true;
            layer.shy = true;
            layer.moveToBeginning();
        }

        if (!layer) {
            throw new Error("Layer not found: " + layerName);
        }

        return markerPropertyForLayer(layer);
    }

    function removePulsarMarkers(markerProperty, prefix, markers) {
        var safePrefix = prefix || "Pulsar Beat";
        var markerLabels = {};
        var markerIndex;

        for (markerIndex = 0; markers && markerIndex < markers.length; markerIndex += 1) {
            markerLabels[markers[markerIndex].label] = true;
        }

        for (var i = markerProperty.numKeys; i >= 1; i -= 1) {
            var marker = markerProperty.keyValue(i);
            var comment = marker.comment || "";
            if (comment.indexOf(safePrefix) === 0
                || comment.indexOf("Pulsar Beat") === 0
                || markerLabels[comment]) {
                markerProperty.removeKey(i);
            }
        }
    }

    function addMarker(markerProperty, marker, settings, compDuration) {
        var time = Math.max(0, Math.min(Number(marker.time) || 0, compDuration));
        var value = new MarkerValue(marker.label || settings.markerPrefix || "Pulsar Beat");
        value.duration = Math.max(0, Number(marker.duration) || 0);

        if (settings.markerColorLabel !== undefined) {
            try {
                value.label = Number(settings.markerColorLabel);
            } catch (error) {}
        }

        markerProperty.setValueAtTime(time, value);
    }

    PulsarSync.applyFile = function (filePath) {
        try {
            var payload = parseJsonPayload(readFile(filePath));
            var settings = payload.settings || {};
            var markers = payload.markers || [];
            var comp = resolveComp(settings);
            var markerProperty;
            var didSyncAudio;
            var i;

            if (!comp) {
                throw new Error(settings.compositionSelection === "compositionName"
                    ? "Composition not found: " + settings.compositionName
                    : "Open or select a composition first.");
            }

            markerProperty = resolveMarkerProperty(comp, settings);
            if (!markerProperty) {
                throw new Error("Could not access the target marker property.");
            }

            app.beginUndoGroup("Pulsar Beat Marker Sync");

            if (settings.clearExistingPulsarMarkers) {
                removePulsarMarkers(markerProperty, settings.markerPrefix, markers);
            }

            for (i = 0; i < markers.length; i += 1) {
                addMarker(markerProperty, markers[i], settings, comp.duration);
            }

            didSyncAudio = syncPreviewAudio(comp, payload, settings);

            app.endUndoGroup();
            return "OK|Applied " + markers.length + " Pulsar markers"
                + (didSyncAudio ? " and preview audio" : "")
                + " to " + comp.name + ".";
        } catch (error) {
            try {
                app.endUndoGroup();
            } catch (ignored) {}

            return "ERROR|" + error.message;
        }
    };
}());
