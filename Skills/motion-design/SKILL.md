---
name: Motion design
triggers: animation, animations, motion design, spring animation, transitions, micro-interactions, reduced motion, animate, easing, parallax, scroll reveal, animated counter, rolling numbers, number animation, layout animation, flip animation, text animation, stagger, variable font, animated typography
---
Prescience [[UI Design/Technical interaction recipes]] and [[UI Design/Materials and motion in Spice Studio]]. Keep content visible before JS. Prefer transform and opacity. Start with 120ms for press, 180–250ms for entry. Use CSS transitions for reversible states:
@media(prefers-reduced-motion:no-preference){
  .item{transition:transform .18s cubic-bezier(.2,.8,.2,1)}
  .item:focus-within{transform:translateY(-3px)}
  @media(hover:hover){.item:hover{transform:translateY(-3px)}}
}
For a local variable font declare its supported weight range in @font-face. Animate font-weight only if line breaks stay stable.

FLIP for reordering persistent nodes. Call flip([...list.children],reorder) with a synchronous update. Use wrappers free of other transforms:
const running=new WeakMap()
function flip(nodes,update){
  const before=nodes.map(n=>n.getBoundingClientRect())
  nodes.forEach(n=>running.get(n)?.cancel())
  update()
  if(matchMedia('(prefers-reduced-motion: reduce)').matches)return
  const after=nodes.map(n=>n.getBoundingClientRect())
  nodes.forEach((n,i)=>{
    const x=before[i].left-after[i].left,y=before[i].top-after[i].top
    if(x||y)running.set(n,n.animate([{transform:'translate('+x+'px,'+y+'px)'},{transform:'none'}],
      {duration:220,easing:'cubic-bezier(.2,.8,.2,1)'}))
  })
}

For counters set font-variant-numeric:tabular-nums and format final text once:
function amount(el,value){
  el.textContent=new Intl.NumberFormat().format(value)
  if(!matchMedia('(prefers-reduced-motion: reduce)').matches)
    el.animate([{opacity:.5,transform:'translateY(.2em)'},{opacity:1,transform:'none'}],160)
}
Stagger decorative copies only with aria-hidden, preserving one readable heading. Stop offscreen loops. Test rapid reversals, reduced motion and narrow reflow.
