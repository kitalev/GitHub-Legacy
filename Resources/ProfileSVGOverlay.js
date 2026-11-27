// Keep the animated SVG in its original img. Only the embedded bitmap and its
// clipping geometry go in an inline SVG, where legacy WebKit can load the JPEG.
(function () {
    var svgNS = 'http://www.w3.org/2000/svg';
    var xlink = 'http://www.w3.org/1999/xlink';
    var nextClip = 0;
    var sourceURL = /^https:\/\/raw\.githubusercontent\.com\/[^?#]+\.svg(?:[?#]|$)/i;

    function copyAttributes(from, to, names) {
        names.split(' ').forEach(function (name) {
            if (from.hasAttribute(name)) to.setAttribute(name, from.getAttribute(name));
        });
    }

    function copyClip(node, parent) {
        var shapes = {
            path: 'd clip-rule transform',
            rect: 'x y width height rx ry transform',
            circle: 'cx cy r transform',
            ellipse: 'cx cy rx ry transform',
            polygon: 'points clip-rule transform'
        };
        for (var child = node.firstChild; child; child = child.nextSibling) {
            if (child.nodeType !== 1) continue;
            var name = child.localName;
            if (!Object.prototype.hasOwnProperty.call(shapes, name) || child.namespaceURI !== svgNS) return false;
            var copy = document.createElementNS(svgNS, name);
            copyAttributes(child, copy, shapes[name]);
            parent.appendChild(copy);
        }
        return true;
    }

    function bitmapLayer(source) {
        if (!source || /<!DOCTYPE/i.test(source)) return null;
        var svg = new DOMParser().parseFromString(source, 'text/xml').documentElement;
        if (svg.namespaceURI !== svgNS || svg.localName !== 'svg') return null;
        var overlay = document.createElementNS(svgNS, 'svg');
        overlay.setAttribute('aria-hidden', 'true');
        overlay.setAttribute('style', 'position:absolute;left:0;top:0;width:100%;height:100%;pointer-events:none');
        copyAttributes(svg, overlay, 'viewBox preserveAspectRatio');
        if (!overlay.hasAttribute('viewBox')) {
            var width = svg.getAttribute('width'), height = svg.getAttribute('height');
            if (!/^\d+(\.\d+)?$/.test(width) || !/^\d+(\.\d+)?$/.test(height) || +width <= 0 || +height <= 0) return null;
            overlay.setAttribute('viewBox', '0 0 ' + width + ' ' + height);
        }
        var images = svg.getElementsByTagNameNS(svgNS, 'image');
        var clips = svg.getElementsByTagNameNS(svgNS, 'clipPath');
        for (var i = 0; i < images.length; i++) {
            var node = images[i];
            var uri = node.getAttributeNS(xlink, 'href') || node.getAttribute('href') || '';
            if (!/^data:image\/(jpeg|png|gif);base64,[A-Za-z0-9+/=\s]+$/i.test(uri)) continue;
            var image = document.createElementNS(svgNS, 'image');
            copyAttributes(node, image, 'x y width height preserveAspectRatio opacity transform');
            var clip = /^url\(#([\w.-]+)\)$/.exec(node.getAttribute('clip-path') || '');
            if (node.hasAttribute('clip-path')) {
                if (!clip) continue;
                var definition;
                for (var j = 0; j < clips.length; j++) {
                    if (clips[j].getAttribute('id') === clip[1]) {
                        definition = clips[j];
                        break;
                    }
                }
                if (!definition) continue;
                var copy = document.createElementNS(svgNS, 'clipPath');
                if (!copyClip(definition, copy)) continue;
                var id = 'gh-bitmap-clip-' + (++nextClip);
                copy.setAttribute('id', id);
                copyAttributes(definition, copy, 'clipPathUnits transform');
                overlay.appendChild(copy);
                image.setAttribute('clip-path', 'url(#' + id + ')');
            }
            var layer = image;
            var parent = node.parentNode;
            while (parent !== svg && parent.namespaceURI === svgNS && parent.localName === 'g' && !parent.hasAttribute('clip-path')) {
                var group = document.createElementNS(svgNS, 'g');
                copyAttributes(parent, group, 'transform opacity');
                group.appendChild(layer);
                layer = group;
                parent = parent.parentNode;
            }
            if (parent !== svg) continue;
            image.setAttributeNS(xlink, 'xlink:href', uri.replace(/\s/g, ''));
            overlay.appendChild(layer);
            return overlay;
        }
        return null;
    }

    function clearOverlay(image) {
        if (image.ghBitmapLayer) {
            var wrapper = image.ghBitmapLayer.parentNode;
            if (wrapper && wrapper.parentNode) wrapper.parentNode.replaceChild(image, wrapper);
            image.ghBitmapLayer = null;
        }
        image.ghBitmapSource = null;
    }

    window.ghClearBitmapOverlay = clearOverlay;
    window.ghPendingBitmapSources = function () {
        var images = document.getElementsByTagName('img');
        var urls = [];
        for (var i = 0; i < images.length; i++) {
            var image = images[i];
            if (image.complete && image.naturalWidth && sourceURL.test(image.src) && image.ghBitmapSource !== image.src) {
                if (urls.indexOf(image.src) < 0) urls.push(image.src);
            }
        }
        return JSON.stringify(urls);
    };

    window.ghInstallBitmapOverlays = function (sources) {
        var images = document.getElementsByTagName('img');
        for (var i = 0; i < images.length; i++) {
            var image = images[i], url = image.src;
            if (!Object.prototype.hasOwnProperty.call(sources, url) || image.ghBitmapSource === url) continue;
            image.ghBitmapSource = url;
            var overlay = bitmapLayer(sources[url]);
            if (!overlay || !image.parentNode) continue;
            var wrapper = document.createElement('span');
            wrapper.style.cssText = 'display:inline-block;position:relative;max-width:100%;vertical-align:bottom;line-height:0';
            image.parentNode.insertBefore(wrapper, image);
            wrapper.appendChild(image);
            wrapper.appendChild(overlay);
            image.ghBitmapLayer = overlay;
        }
    };
}());
