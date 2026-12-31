---
name: Motion design
triggers: animation, animations, motion design, spring animation, transitions, micro-interactions, reduced motion, animate
---
Tie movement to state. Use direct feedback for frequent actions, a short ease-out for entry and a faster exit. Start with 120ms for a press and 180ms for a popover. Example
@media (prefers-reduced-motion:no-preference){.popover[open]{animation:reveal 180ms cubic-bezier(.2,.8,.2,1)}@keyframes reveal{from{opacity:0;transform:translateY(4px)}}}
For native spring feedback start with duration 0.25 and bounce 0.12. Preserve current progress on reversal. Skip decorative motion with reduced motion and stop offscreen loops. Test repeated toggles and immediate dismissal.
