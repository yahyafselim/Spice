---
name: Liquid glass CSS
triggers: liquid glass, liquidglass, glassmorphism, frosted glass, glass effect, glass ui, glassy, backdrop filter, glass navigation, glass cards
---
Prescience [[UI Design/Materials and motion in Spice Studio]].
Use for web surfaces. Start with a single floating control over a detailed backdrop. Blur samples pixels BEHIND the element. A solid parent or uniform background hides it. Try this local CSS, adapting selectors and colors to the project:

.scene{background:radial-gradient(ellipse at 15% 20%,#376099,transparent 55%),radial-gradient(ellipse at 85% 80%,#994537,transparent 60%),#111827}
.glass{position:relative;border-radius:1.5rem;padding:1rem 1.4rem;color:white;background:#182336;border:1px solid #ffffff52;box-shadow:inset 0 1px 1px #ffffff85,inset 0 -2px 4px #ffffff20,0 12px 32px #08122640}
@supports ((backdrop-filter:blur(1px)) or (-webkit-backdrop-filter:blur(1px))){
.glass{background:linear-gradient(135deg,#ffffff26,transparent 45%),#08132699;-webkit-backdrop-filter:blur(16px) saturate(145%);backdrop-filter:blur(16px) saturate(145%)}
.glass::before{content:"";position:absolute;inset:1px;border-radius:inherit;pointer-events:none;background:radial-gradient(90% 55% at 28% 0%,#fff3,transparent 72%)}
}
@media (prefers-reduced-transparency:reduce),(prefers-contrast:more){.glass{background:#182336;-webkit-backdrop-filter:none;backdrop-filter:none}.glass::before{display:none}}

The bright inner lip and curved highlight simulate a lens. Blur alone cannot refract. For real edge displacement on a known image, clip an aligned duplicate of that image under the label and apply an SVG feDisplacementMap to the duplicate only. Use neutral red/green channels at 50% in the center and ramp outward at the rim, scale 6–12. Never distort text. Avoid nested filters, full-screen blur or animating blur radius. Verify readability over the brightest content, keyboard focus, scrolling and fallback with both filters disabled. Static audits cannot verify optical effects.
