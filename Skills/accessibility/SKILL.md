---
name: Accessibility
triggers: accessibility, accessible, screen reader, keyboard navigation, focus order, wcag, color contrast, colour contrast, a11y, voiceover, focus trap, modal dialog, form validation, keyboard accessible, focus management, aria
---
Prescience [[UI Design/Standards citations]] · WCAG 2.2 and Apple Accessibility. Prefer native controls in reading order. Use visible labels, persistent descriptions and text errors. Example inside a form with a submit button, script after markup:

<label for="mail">Email</label>
<input type="email" autocomplete="email" id="mail" required aria-describedby="problem">
<p id="problem" role="alert"></p>
<script>
const mail=document.querySelector('#mail'), problem=document.querySelector('#problem')
mail.addEventListener('invalid',e=>{
  e.preventDefault()
  mail.setAttribute('aria-invalid','true')
  problem.textContent=mail.validationMessage
  mail.focus()
})
mail.oninput=()=>{
  if(mail.validity.valid){
    mail.removeAttribute('aria-invalid')
    problem.textContent=''
  }
}
</script>

For modal confirmation use native inert background, focus containment and Escape. Keep cancel first and restore focus on every close:
<button type="button" id="openInfo">Details</button>
<dialog aria-labelledby="title"><h2 id="title">Details</h2>
<form method="dialog"><button autofocus>Close</button></form></dialog>
<script>
const openerButton=document.querySelector('#openInfo'), panel=document.querySelector('dialog')
openerButton.onclick=()=>panel.showModal()
panel.onclose=()=>openerButton.focus()
</script>

:focus-visible{outline:3px solid currentColor;outline-offset:4px}
@media(forced-colors:active){button{border:1px solid ButtonText}}

Test Tab and reverse, Enter, Space, Escape, VoiceOver names, 200% zoom and reflow at 320 CSS px. Aim for 4.5:1 body, 3:1 large text and essential control visuals. Check focus against both adjacent colors. Use role=status for routine async changes. Run audit_ui on static HTML. Report untested keyboard and dynamic states explicitly.
