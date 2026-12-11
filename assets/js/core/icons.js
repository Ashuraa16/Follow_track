(function (global) {
  "use strict";

  const namespace = "http://www.w3.org/2000/svg";
  const shapes = {
    "link-2": [
      ["path", { d: "M10 13a5 5 0 0 0 7.07 0l3-3a5 5 0 0 0-7.07-7.07l-1.72 1.71" }],
      ["path", { d: "M14 11a5 5 0 0 0-7.07 0l-3 3A5 5 0 0 0 12 21.07l1.71-1.71" }]
    ],
    "book-open": [
      ["path", { d: "M12 7v14" }],
      ["path", { d: "M3 18V5a2 2 0 0 1 2-2h3a4 4 0 0 1 4 4 4 4 0 0 1 4-4h3a2 2 0 0 1 2 2v13a1 1 0 0 1-1 1h-4a4 4 0 0 0-4 2 4 4 0 0 0-4-2H4a1 1 0 0 1-1-1Z" }]
    ],
    "arrow-up-right": [
      ["path", { d: "M7 7h10v10" }],
      ["path", { d: "M7 17 17 7" }]
    ],
    calendar: [
      ["path", { d: "M8 2v4M16 2v4" }],
      ["rect", { x: "3", y: "4", width: "18", height: "18", rx: "2" }],
      ["path", { d: "M3 10h18" }]
    ],
    layers: [
      ["path", { d: "m12 2 9 5-9 5-9-5 9-5Z" }],
      ["path", { d: "m3 12 9 5 9-5" }],
      ["path", { d: "m3 17 9 5 9-5" }]
    ],
    "square-check-big": [
      ["path", { d: "m9 11 3 3L22 4" }],
      ["path", { d: "M21 12v7a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h11" }]
    ],
    target: [
      ["circle", { cx: "12", cy: "12", r: "10" }],
      ["circle", { cx: "12", cy: "12", r: "6" }],
      ["circle", { cx: "12", cy: "12", r: "2" }]
    ],
    zap: [
      ["path", { d: "M4 14a1 1 0 0 1-.78-1.63l8.4-10.5A.5.5 0 0 1 12.5 2l-1.2 7h7.7a1 1 0 0 1 .78 1.63l-8.4 10.5a.5.5 0 0 1-.88-.13l1.2-7H4Z" }]
    ],
    "chart-column": [
      ["path", { d: "M3 3v18h18" }],
      ["rect", { x: "7", y: "10", width: "3", height: "7", rx: ".5" }],
      ["rect", { x: "14", y: "5", width: "3", height: "12", rx: ".5" }]
    ],
    "circle-check": [
      ["circle", { cx: "12", cy: "12", r: "10" }],
      ["path", { d: "m8 12 3 3 5-6" }]
    ],
    check: [
      ["path", { d: "m20 6-11 11-5-5" }]
    ],
    play: [
      ["path", { d: "m7 4 14 8-14 8V4Z" }]
    ],
    circle: [
      ["circle", { cx: "12", cy: "12", r: "9" }]
    ],
    "code-xml": [
      ["path", { d: "m18 16 4-4-4-4" }],
      ["path", { d: "m6 8-4 4 4 4" }],
      ["path", { d: "m14.5 4-5 16" }]
    ],
    clock: [
      ["circle", { cx: "12", cy: "12", r: "10" }],
      ["path", { d: "M12 6v6l4 2" }]
    ],
    "chevron-down": [
      ["path", { d: "m6 9 6 6 6-6" }]
    ],
    timer: [
      ["path", { d: "M10 2h4" }],
      ["path", { d: "M12 14l4-4" }],
      ["circle", { cx: "12", cy: "14", r: "8" }]
    ],
    "trending-up": [
      ["path", { d: "m22 7-8.5 8.5-5-5L2 17" }],
      ["path", { d: "M16 7h6v6" }]
    ],
    "calendar-days": [
      ["path", { d: "M8 2v4M16 2v4" }],
      ["rect", { x: "3", y: "4", width: "18", height: "18", rx: "2" }],
      ["path", { d: "M3 10h18M8 14h.01M12 14h.01M16 14h.01M8 18h.01M12 18h.01M16 18h.01" }]
    ],
    award: [
      ["circle", { cx: "12", cy: "8", r: "6" }],
      ["path", { d: "m8.2 13.5-1.4 8.1L12 19l5.2 2.6-1.4-8.1" }]
    ],
    trophy: [
      ["path", { d: "M8 21h8M12 17v4M7 4h10v5a5 5 0 0 1-10 0V4Z" }],
      ["path", { d: "M7 6H4v2a4 4 0 0 0 4 4M17 6h3v2a4 4 0 0 1-4 4" }]
    ],
    shield: [
      ["path", { d: "M12 22s8-4 8-11V5l-8-3-8 3v6c0 7 8 11 8 11Z" }]
    ],
    crown: [
      ["path", { d: "m2 8 5 4 5-7 5 7 5-4-2 12H4L2 8Z" }],
      ["path", { d: "M4 20h16" }]
    ],
    info: [
      ["circle", { cx: "12", cy: "12", r: "10" }],
      ["path", { d: "M12 16v-4M12 8h.01" }]
    ],
    sun: [
      ["circle", { cx: "12", cy: "12", r: "4" }],
      ["path", { d: "M12 2v2M12 20v2M4.93 4.93l1.42 1.42m11.3 11.3 1.42 1.42M2 12h2m16 0h2M4.93 19.07l1.42-1.42m11.3-11.3 1.42-1.42" }]
    ],
    flame: [
      ["path", { d: "M8.5 14.5A2.5 2.5 0 0 0 11 12c0-1.38-.5-2-1-3 3 1 5 4.5 5 7a4 4 0 0 1-8 0c0-1.5.5-3 2-5 .5 1 .5 2 1.5 3.5Z" }],
      ["path", { d: "M12 22a8 8 0 0 0 8-8c0-4-2-7-6-10 .5 3-1 5-3 6-1-3-3-5-5-6 0 4-2 6.5-2 10a8 8 0 0 0 8 8Z" }]
    ],
    "refresh-cw": [
      ["path", { d: "M20 7v5h-5" }],
      ["path", { d: "M4 17v-5h5" }],
      ["path", { d: "M5.6 9a7 7 0 0 1 11.6-2L20 12M4 12l2.8 5a7 7 0 0 0 11.6-2" }]
    ],
    "arrow-up": [
      ["path", { d: "M12 19V5M5 12l7-7 7 7" }]
    ],
    "arrow-down": [
      ["path", { d: "M12 5v14m7-7-7 7-7-7" }]
    ],
    "rotate-ccw": [
      ["path", { d: "M3 7v5h5" }],
      ["path", { d: "M4.6 16a8 8 0 1 0 .4-9.2L3 12" }]
    ]
  };

  function create(name, className) {
    const shape = shapes[name];
    if (!shape) throw new RangeError(`Unknown Follow Track icon: ${name}`);

    const icon = document.createElementNS(namespace, "svg");
    icon.setAttribute("class", className ? `sp-icon ${className}` : "sp-icon");
    icon.setAttribute("viewBox", "0 0 24 24");
    icon.setAttribute("width", "24");
    icon.setAttribute("height", "24");
    icon.setAttribute("fill", "none");
    icon.setAttribute("stroke", "currentColor");
    icon.setAttribute("stroke-width", "1.75");
    icon.setAttribute("stroke-linecap", "round");
    icon.setAttribute("stroke-linejoin", "round");
    icon.setAttribute("aria-hidden", "true");
    icon.setAttribute("focusable", "false");

    shape.forEach(([tagName, attributes]) => {
      const element = document.createElementNS(namespace, tagName);
      Object.entries(attributes).forEach(([key, value]) => element.setAttribute(key, value));
      icon.append(element);
    });
    return icon;
  }

  global.FollowTrackIcons = Object.freeze({ create });
})(window);
