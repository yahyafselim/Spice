---
name: UI design
triggers: design a website, build a website, web page, website, landing page, user interface, dashboard, redesign, ui design, design system, liquid glass, design an app, build a site, portfolio, portfolios, personal site, responsive layout, css grid, responsive design, glassmorphism, liquidglass, frosted glass, typography, responsive grid, responsive website, spacing, fluent, material design, carbon design
---
Prescience [[UI Design/Implementation defaults]] and [[UI Design/Standards citations]] · Fluent, Material and Carbon.
Inspect nearby screens, styles and any supplied references first. Preserve established conventions and confirmed preferences for this project. Identify one main task, a focal point and the interaction that completes it. Use semantic controls, a clear type scale, reusable spacing and color variables. Show realistic content, useful empty states and errors. Avoid repeated decorative panels and unrelated accents.
For a landing page, pair a specific promise and action with evidence of the product. For a dashboard, organize around decisions, align shared units, and keep filters near results. Use local assets only. Test narrow and wide layouts. Run audit_ui on final static HTML, fix relevant overflow, contrast, naming and target-size findings, then recheck. Check keyboard focus and reduced motion in source. Report limitations for interactive states. Save confirmed project-specific preferences with the project name only when appropriate.

For responsive HTML use a viewport meta tag and start with a fluid container. Adapt this CSS:
*,*::before,*::after{box-sizing:border-box}
.wrap{width:min(72rem,100% - 2rem);margin-inline:auto}
.work{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,19rem),1fr));gap:clamp(1rem,3vw,2rem)}
.work>*{min-width:0;overflow-wrap:anywhere}
.work img{display:block;width:100%;aspect-ratio:4/3;object-fit:cover}
h1{font-size:clamp(2.4rem,1.5rem + 5vw,6rem);line-height:1.05;text-wrap:balance}
:focus-visible{outline:3px solid currentColor;outline-offset:4px}
For a portfolio use real local work, one featured piece and direct project links. Use object-fit:contain for uncropped screenshots. If a grid overflows, inspect intrinsic widths and long labels before hiding overflow. Keep sticky navigation clear of anchor targets with scroll-margin-top.
