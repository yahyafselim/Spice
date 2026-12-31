---
name: UI audit
triggers: audit ui, ui audit, review the design, review the ui, design critique, polish the ui, polish this website, visual review, audit the ui, redesign, horizontal overflow, layout shift, clipped text, fix overflow, contrast audit, broken layout
---
Prescience [[UI Design/Standards citations]] · WCAG 2.2, Fluent layout and Apple Accessibility. Inspect source and run audit_ui on static HTML. Compare 390 and 1280px. Report file, selector, state, evidence and smallest fix. For review only do not edit. For implementation retest after each targeted fix.

Optional browser diagnostic for a live page, never claim audit_ui ran JS:
const width=document.documentElement.clientWidth
const suspects=[...document.querySelectorAll('body *')].filter(el=>{
  const r=el.getBoundingClientRect()
  return r.width>0 && (r.left < -1 || r.right > width+1)
})
console.table(suspects.map(el=>[el.tagName,el.className,el.scrollWidth,el.clientWidth]))
Check intentional scrollers and transformed offscreen menus before treating results as bugs. Find the first oversized ancestor. For a shrinking grid track and long identifiers:
.shell{display:grid;grid-template-columns:auto minmax(0,1fr)}
.shell>main{min-width:0;overflow-wrap:anywhere}
@media(max-width:40rem){.shell{grid-template-columns:1fr}}
For layout shifts set intrinsic image width and height attributes, then max-width:100% and height:auto. Avoid hiding overflow on body.

For opaque sRGB channel arrays [0..255] calculate contrast before rounding:
function ratio(a,b){
  function lum(rgb){
    const [r,g,blue]=rgb.map(v=>v/255).map(x=>x<=.04045?x/12.92:((x+.055)/1.055)**2.4)
    return .2126*r+.7152*g+.0722*blue
  }
  const x=lum(a),y=lum(b)
  return (Math.max(x,y)+.05)/(Math.min(x,y)+.05)
}
Check 4.5:1 body, 3:1 large text. For transparency composite over actual backgrounds first. Check cascade order, specificity, active breakpoints and hover/focus colors. Static checks cannot verify script-built states, keyboard paths or real imagery. Flag these for manual testing.
