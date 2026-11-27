// Render compatible animated banners directly so WebKit can repaint their changing regions.
// Other SVG images can still receive an inline layer for the embedded bitmap.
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

    function bitmapLayer(svg) {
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

    function nextElement(node) {
        do { node = node.nextSibling; } while (node && node.nodeType !== 1);
        return node;
    }

    function typewriter(svg) {
        var groups = svg.getElementsByTagNameNS(svgNS, 'g');
        var clips = svg.getElementsByTagNameNS(svgNS, 'clipPath');
        for (var i = 0; i < groups.length; i++) {
            var group = groups[i];
            var clip = /^url\(#([\w.-]+)\)$/.exec(group.getAttribute('clip-path') || '');
            var text = group.getElementsByTagNameNS(svgNS, 'text')[0];
            var cursor = nextElement(group);
            if (!clip || !text || !cursor || cursor.localName !== 'rect') continue;
            var slide = cursor.getElementsByTagNameNS(svgNS, 'animateTransform')[0];
            if (!slide || slide.getAttribute('type') !== 'translate') continue;
            for (var j = 0; j < clips.length; j++) {
                if (clips[j].getAttribute('id') !== clip[1]) continue;
                var rect = clips[j].getElementsByTagNameNS(svgNS, 'rect')[0];
                var reveal = rect && rect.getElementsByTagNameNS(svgNS, 'animate')[0];
                if (reveal && reveal.getAttribute('attributeName') === 'width' &&
                    reveal.getAttribute('calcMode') === 'discrete' && reveal.getAttribute('fill') === 'freeze' &&
                    reveal.getAttribute('keyTimes') && reveal.getAttribute('keyTimes') === slide.getAttribute('keyTimes')) {
                    return { text: text, rect: rect, reveal: reveal, cursor: cursor, slide: slide };
                }
            }
        }
        return null;
    }

    // Copy only passive geometry, embedded bitmap bytes and numeric animations.
    // The source is third-party XML. Its stylesheets, scripts and event handlers
    // never enter the README document.
    function copyBanner(svg) {
        var attributes = {
            svg: 'viewBox preserveAspectRatio aria-label',
            title: '', desc: '', g: '', defs: '', clipPath: 'clipPathUnits',
            path: 'd', rect: 'x y width height rx ry', circle: 'cx cy r',
            ellipse: 'cx cy rx ry', polygon: 'points', polyline: 'points', line: 'x1 x2 y1 y2',
            text: 'x y text-anchor', tspan: 'x y dx dy',
            image: 'x y width height preserveAspectRatio',
            animate: 'attributeName from to values keyTimes keySplines calcMode dur begin repeatCount',
            animateTransform: 'attributeName attributeType type from to values keyTimes keySplines calcMode dur begin repeatCount'
        };
        var prefix = 'gh-banner-' + (++nextClip) + '-';
        function copy(node) {
            if (node.nodeType === 3 || node.nodeType === 4) return document.createTextNode(node.nodeValue);
            var name = node.localName;
            if (node.namespaceURI !== svgNS || !Object.prototype.hasOwnProperty.call(attributes, name)) return null;
            var element = document.createElementNS(svgNS, name);
            if (name === 'animate' || name === 'animateTransform') {
                var target = node.getAttribute('attributeName');
                var begin = node.getAttribute('begin');
                if ((name === 'animate' && target !== 'width' && target !== 'opacity') ||
                    (name === 'animateTransform' && target !== 'transform') ||
                    (begin && !/^\d+(\.\d+)?m?s$/.test(begin))) return null;
            }
            copyAttributes(node, element, attributes[name]);
            copyAttributes(node, element, 'transform opacity fill-rule clip-rule stroke-width');
            ['fill', 'stroke'].forEach(function (attribute) {
                var paint = node.getAttribute(attribute) || '';
                if (/^(#[0-9a-f]{3,8}|[a-z]+)$/i.test(paint)) element.setAttribute(attribute, paint);
            });
            var id = node.getAttribute('id') || '';
            if (/^[\w.-]+$/.test(id)) element.setAttribute('id', prefix + id);
            var clip = /^url\(#([\w.-]+)\)$/.exec(node.getAttribute('clip-path') || '');
            if (clip) element.setAttribute('clip-path', 'url(#' + prefix + clip[1] + ')');
            if (name === 'text' || name === 'tspan') {
                var style = node.getAttribute('style') || '';
                var size = /(?:^|;)\s*font-size:\s*([\d.]+)px/.exec(style);
                var weight = /(?:^|;)\s*font-weight:\s*([\d]+)(?:\s*;|$)/.exec(style);
                if (size) element.setAttribute('font-size', size[1]);
                if (weight) element.setAttribute('font-weight', weight[1]);
            }
            if (name === 'image') {
                var uri = node.getAttributeNS(xlink, 'href') || node.getAttribute('href') || '';
                if (!/^data:image\/(jpeg|png|gif);base64,[A-Za-z0-9+/=\s]+$/i.test(uri)) return null;
                element.setAttributeNS(xlink, 'xlink:href', uri.replace(/\s/g, ''));
            }
            for (var child = node.firstChild; child; child = child.nextSibling) {
                // An animated clip only supports the geometry copied above. Preserve
                // the original img if another drawing feature is required.
                if (child.nodeType === 8 || (child.namespaceURI === svgNS && child.localName === 'style')) continue;
                var cloned = copy(child);
                if (!cloned) return null;
                element.appendChild(cloned);
            }
            return element;
        }
        return copy(svg);
    }

    function adjustTypewriter(banner, motion) {
        var textX = +motion.text.getAttribute('x');
        var clipX = +motion.rect.getAttribute('x');
        var widths = motion.reveal.getAttribute('values').split(';').map(Number);
        var oldWidth = widths[widths.length - 1];
        var advance = motion.text.getComputedTextLength();
        if (!(oldWidth > 0 && advance > 0)) return false;

        var viewBox = banner.getAttribute('viewBox').split(/[\s,]+/).map(Number);
        var available = viewBox[0] + viewBox[2] - textX - 12;
        if (!(available > 0)) return false;
        if (advance > available) {
            var size = +motion.text.getAttribute('font-size');
            if (!(size > 0)) return false;
            motion.text.setAttribute('font-size', size * available / advance);
            advance = motion.text.getComputedTextLength();
        }

        var box = motion.text.getBBox();
        var width = Math.max(advance, box.x + box.width - textX) + textX - clipX + 1;
        motion.rect.setAttribute('width', width);
        motion.reveal.setAttribute('values', widths.map(function (step) {
            return (step * width / oldWidth).toFixed(3);
        }).join(';'));
        motion.reveal.setAttribute('calcMode', 'linear');
        motion.cursor.setAttribute('x', clipX + width);
        motion.slide.setAttribute('values', widths.map(function (step) {
            return (width * (step / oldWidth - 1)).toFixed(3) + ' 0';
        }).join(';'));
        motion.slide.setAttribute('calcMode', 'linear');
        return true;
    }

    function installInlineBanner(image, svg) {
        if (!image.naturalHeight || !svg.hasAttribute('viewBox') || !typewriter(svg) ||
            !svg.getElementsByTagNameNS(svgNS, 'image').length) return false;
        var banner = copyBanner(svg);
        var motion = banner && typewriter(banner);
        if (!motion || !motion.text.getComputedTextLength || !motion.text.getBBox) return false;

        var wrapper = document.createElement('span');
        wrapper.style.cssText = 'display:inline-block;position:relative;max-width:100%;vertical-align:bottom;line-height:0';
        var width = image.getAttribute('width') || '';
        wrapper.style.width = /^\d+(\.\d+)?%$/.test(width) ? width :
            ((/^\d+(\.\d+)?$/.test(width) ? width : image.naturalWidth) + 'px');
        var spacer = document.createElement('span');
        spacer.style.cssText = 'display:block;height:0;padding-top:' + (100 * image.naturalHeight / image.naturalWidth) + '%';
        banner.setAttribute('style', 'position:absolute;left:0;top:0;width:100%;height:100%');
        banner.setAttribute('role', 'img');
        if (!banner.hasAttribute('aria-label') && image.alt) banner.setAttribute('aria-label', image.alt);
        banner.setAttribute('font-family', 'Helvetica, Arial, sans-serif');
        image.parentNode.insertBefore(wrapper, image);
        wrapper.appendChild(image);
        wrapper.appendChild(spacer);
        wrapper.appendChild(banner);
        image.ghBannerDisplay = image.style.display || '';
        image.style.display = 'none';
        image.ghBitmapLayer = banner;
        try {
            if (adjustTypewriter(banner, motion)) return true;
        } catch (error) {
            // The original img remains available on WebKit builds with incomplete SVG metrics.
        }
        clearOverlay(image);
        return false;
    }

    function clearOverlay(image) {
        if (image.ghBitmapLayer) {
            var wrapper = image.ghBitmapLayer.parentNode;
            if (wrapper && wrapper.parentNode) wrapper.parentNode.replaceChild(image, wrapper);
            image.ghBitmapLayer = null;
            if (image.ghBannerDisplay !== undefined) {
                image.style.display = image.ghBannerDisplay;
                delete image.ghBannerDisplay;
            }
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
            var source = sources[url];
            if (!source || /<!DOCTYPE/i.test(source) || !image.parentNode) continue;
            var svg = new DOMParser().parseFromString(source, 'text/xml').documentElement;
            if (svg.namespaceURI !== svgNS || svg.localName !== 'svg') continue;
            if (installInlineBanner(image, svg)) continue;
            image.ghBitmapSource = url;
            var overlay = bitmapLayer(svg);
            if (!overlay) continue;
            var wrapper = document.createElement('span');
            wrapper.style.cssText = 'display:inline-block;position:relative;max-width:100%;vertical-align:bottom;line-height:0';
            image.parentNode.insertBefore(wrapper, image);
            wrapper.appendChild(image);
            wrapper.appendChild(overlay);
            image.ghBitmapLayer = overlay;
        }
    };
}());
