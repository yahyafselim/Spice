---
name: Design engineering
triggers: design engineering, interaction design, microinteractions, component library, design system, button states, interaction feedback, copy button, clipboard, loading button, toggle switch, async button, interactive controls, drag and drop, drag drop, reorder, sortable list, drag handle, progress bar
---
Prescience [[UI Design/Technical interaction recipes]]. Adapt these dependency-free patterns to existing state and tokens.

Async action with stable width, pending guard and honest outcome. Provide selectable text when offline clipboard permissions fail:
<code id="value">Example</code>
<button type="button" id="copy">Copy</button><span role="status" id="result"></span>
<script>
const copy=document.querySelector('#copy'), result=document.querySelector('#result')
copy.onclick=async()=>{
  if(copy.disabled)return
  copy.disabled=true
  result.textContent='Copying…'
  try{
    await navigator.clipboard.writeText(document.querySelector('#value').textContent)
    result.textContent='Copied'
  }catch{result.textContent='Select the text and copy manually.'}
  finally{copy.disabled=false}
}
</script>
#copy{min-inline-size:6rem;min-block-size:44px}
#copy:disabled{cursor:wait}
@media(prefers-reduced-motion:no-preference){#copy{transition:transform 120ms ease-out}#copy:active{transform:scale(.98)}}

Sortable list: bind real Move up/down buttons per li to move(item,-1 or 1,button). Use stable item IDs, announce position in a role=status element. In a framework reorder the data array instead of mutating DOM.
function move(item,delta,button){
  const list=item.parentElement, rows=[...list.children]
  const i=rows.indexOf(item)+delta
  if(!rows[i])return
  list.insertBefore(item,delta<0?rows[i]:rows[i].nextSibling)
  button.focus()
  result.textContent='Position '+(i+1)+' of '+rows.length
}
For pointer dragging capture pointer on a handle, preview with transform and placeholder, commit only on pointerup. Reset on pointercancel or Escape. Never require dragging. Test first/last, rapid clicks and failed actions.
For switches use a labeled checkbox with role="switch" and style :checked. For progress use <progress max="100" value="35" aria-label="Upload"></progress>, omitting value when total unknown.
