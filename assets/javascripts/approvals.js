// Approvals: inline boxes in the ticket panel, the approver picker and the
// new-ticket switch. Plain DOM; the forms themselves are sent by rails-ujs (data-remote).
(function () {
  'use strict';

  // Opens the inline box named by the button, closes the others; the same button closes it again.
  // A button that names a person (the x on a chip) also picks them in the box; the x of somebody
  // else then switches the person instead of closing the box.
  function toggleBox(button) {
    var panel = button.closest('.approval-panel');
    if (!panel) { return; }
    var action = button.getAttribute('data-approval-open');
    var person = button.getAttribute('data-person');
    panel.querySelectorAll('.approval-box').forEach(function (box) {
      var match = box.getAttribute('data-action') === action;
      var select = match && person ? box.querySelector('select') : null;
      var switched = select && !box.hidden && select.value !== person;
      if (select) { select.value = person; }
      var show = match && (box.hidden || switched);
      box.hidden = !show;
      if (show) {
        var field = box.querySelector('textarea, select, input:not([type=hidden]), .approval-sortable .approval-tag');
        if (field) { field.focus(); }
      }
    });
  }

  function addTag(select) {
    var picker = select.closest('.approval-picker');
    var option = select.options[select.selectedIndex];
    if (!option || !option.value) { return; }
    var tag = picker.querySelector('.approval-tag-template').content.firstElementChild.cloneNode(true);
    tag.querySelector('input').value = option.value;
    tag.querySelector('.approval-tag-name').textContent = option.textContent;
    picker.querySelector('.approval-tags').appendChild(tag);
    option.remove();
    select.selectedIndex = 0;
  }

  function removeTag(button) {
    var picker = button.closest('.approval-picker');
    var tag = button.closest('.approval-tag');
    var option = document.createElement('option');
    option.value = tag.querySelector('input').value;
    option.textContent = tag.querySelector('.approval-tag-name').textContent;
    picker.querySelector('.approval-add').appendChild(option);
    tag.remove();
  }

  // Drag to reorder: the picker's tags and the "Change order" box's chips. Pointer events cover mouse
  // and touch; the chip itself moves through the list as the pointer passes other chips' middles.
  // Left/right arrows move a focused chip. Hidden inputs move with their chips, so a form sends the
  // order it shows.
  var SORTABLE = '.approval-tags, .approval-sortable';
  var drag = null;

  function sortableList(chip) {
    var list = chip && chip.parentElement;
    return list && list.matches(SORTABLE) ? list : null;
  }

  document.addEventListener('pointerdown', function (event) {
    if (drag || !event.isPrimary || event.button !== 0 || event.target.closest('.approval-tag-remove')) { return; }
    var chip = event.target.closest('.approval-tag');
    var list = sortableList(chip);
    if (!list || list.children.length < 2) { return; }
    drag = { chip: chip, list: list, x: event.clientX, y: event.clientY, id: event.pointerId, moved: false };
  });

  document.addEventListener('pointermove', function (event) {
    if (!drag || event.pointerId !== drag.id) { return; }
    if (event.buttons === 0) { endDrag(event); return; } // the release was lost (context menu, window switch)
    if (!drag.moved) {
      if (Math.abs(event.clientX - drag.x) + Math.abs(event.clientY - drag.y) < 5) { return; }
      drag.moved = true;
      drag.chip.classList.add('approval-dragging');
    }
    event.preventDefault();
    var over = document.elementFromPoint(event.clientX, event.clientY);
    var target = over && over.closest('.approval-tag');
    if (!target || target === drag.chip || target.parentElement !== drag.list) { return; }
    var box = target.getBoundingClientRect();
    var own = drag.chip.getBoundingClientRect();
    var sameLine = Math.abs(box.top - own.top) < box.height / 2;
    var targetFirst = drag.chip.compareDocumentPosition(target) & Node.DOCUMENT_POSITION_PRECEDING;
    var mid = box.left + box.width / 2;
    if (targetFirst && (!sameLine || event.clientX < mid)) {
      drag.list.insertBefore(drag.chip, target);
    } else if (!targetFirst && (!sameLine || event.clientX > mid)) {
      drag.list.insertBefore(drag.chip, target.nextSibling);
    }
  });

  function endDrag(event) {
    if (!drag || event.pointerId !== drag.id) { return; }
    drag.chip.classList.remove('approval-dragging');
    drag = null;
  }
  document.addEventListener('pointerup', endDrag);
  document.addEventListener('pointercancel', endDrag);

  document.addEventListener('keydown', function (event) {
    var chip = event.target;
    if (!(chip instanceof Element) || !chip.matches('.approval-tag')) { return; }
    var list = sortableList(chip);
    if (!list) { return; }
    if (event.key === 'ArrowLeft' && chip.previousElementSibling) {
      list.insertBefore(chip, chip.previousElementSibling);
    } else if (event.key === 'ArrowRight' && chip.nextElementSibling) {
      list.insertBefore(chip.nextElementSibling, chip);
    } else {
      return;
    }
    event.preventDefault();
    chip.focus();
  });

  // A ticket with no approval yet: its hidden box carries a plain "Ask for approval" link, shown in
  // the ticket's top action row (core has no hook there), before the "..." menu. Run on page load
  // and after every panel redraw; a redrawn box with an approval has no link, so it goes away.
  function placeAskLink() {
    document.querySelectorAll('.approval-ask-link').forEach(function (link) { link.remove(); });
    var template = document.querySelector('#approval-panel template.approval-ask-template');
    var menu = document.querySelector('#content > .contextual');
    if (!template || !menu) { return; }
    var link = template.content.firstElementChild.cloneNode(true);
    link.setAttribute('aria-expanded', String(!document.getElementById('approval-panel').hidden));
    menu.insertBefore(link, menu.querySelector(':scope > .drdn'));
  }
  window.approvals = { placeAskLink: placeAskLink };
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', placeAskLink);
  } else {
    placeAskLink();
  }

  // The top link opens the box with the approver picker; clicking it again closes it.
  function toggleAsk(link) {
    var panel = document.getElementById('approval-panel');
    if (!panel) { return; }
    panel.hidden = !panel.hidden;
    link.setAttribute('aria-expanded', String(!panel.hidden));
    if (panel.hidden) { return; }
    panel.scrollIntoView({ block: 'nearest' });
    var field = panel.querySelector('form[data-action=ask] .approval-add');
    if (field) { field.focus({ preventScroll: true }); }
  }

  document.addEventListener('click', function (event) {
    var ask = event.target.closest('.approval-ask-link');
    if (ask) { event.preventDefault(); toggleAsk(ask); return; }
    var opener = event.target.closest('[data-approval-open]');
    if (opener) { toggleBox(opener); return; }
    var remover = event.target.closest('.approval-tag-remove');
    if (remover) { removeTag(remover); }
  });

  // Reject stays disabled until a reason is typed.
  document.addEventListener('input', function (event) {
    var field = event.target;
    if (!field.matches('textarea[data-required]')) { return; }
    var submit = field.closest('form').querySelector('button[type=submit]');
    if (submit) { submit.disabled = field.value.trim() === ''; }
  });

  document.addEventListener('change', function (event) {
    var target = event.target;
    if (target.matches('.approval-add')) { addTag(target); }
    if (target.id === 'approval_next_id') {
      // "Assign to" is for the final approval (drawn only when nobody else is pending): naming a
      // next approver means this approval does not complete the round, so it goes away
      var assign = target.closest('.approval-box').querySelector('[data-approval-assign]');
      if (assign) { assign.hidden = target.value !== ''; }
    }
    if (target.id === 'approval_requested') {
      var fields = document.getElementById('approval-switch-fields');
      if (fields) { fields.hidden = !target.checked; }
    }
  });
})();
