(function () {
    "use strict";

    function CSInterface() {}

    CSInterface.prototype.evalScript = function (script, callback) {
        if (!window.__adobe_cep__) {
            if (callback) {
                callback("ERROR|CEP bridge is not available.");
            }
            return;
        }

        window.__adobe_cep__.evalScript(script, callback || function () {});
    };

    window.CSInterface = CSInterface;
}());
