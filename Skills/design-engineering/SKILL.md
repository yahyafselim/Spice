---
name: Design engineering
triggers: design engineering, interaction design, microinteractions, component library, design system, button states, interaction feedback
---
Use existing components and tokens. Define default, hover, keyboard focus, pressed, pending, disabled and failure states. Preserve dimensions when a label becomes progress. Prevent double submission, keep cancel reachable, restore focus and announce success. Use pointer hover only as enhancement. Keep motion interruptible. Example local CSS for a button press
@media (prefers-reduced-motion:no-preference){.action{transition:transform 120ms ease-out}.action:active{transform:scale(.98)}}
Keep the focus ring outside clipping ancestors. Verify rapid activation, cancellation and narrow layouts.
