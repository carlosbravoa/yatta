<script lang="ts">
  import { openPath, revealItemInDir } from "@tauri-apps/plugin-opener";
  import { marked } from "marked";
  import { untrack } from "svelte";
  import { api } from "../api";
  import { checklistProgress, toggleChecklistItem } from "../checklist";
  import { tagStyle } from "../colors";
  import { addDays, formatLong, toISO, todayISO } from "../dates";
  import { undoable } from "../history";
  import { matchDate } from "../quickadd";
  import { confetti } from "../confetti";
  import { store } from "../store.svelte";
  import { PRIORITIES, PRIORITY_LABEL, type Priority, type Status, type Task } from "../types";
  import { FILE_MANAGER } from "../platform";
  import Icon from "./Icon.svelte";

  let { task }: { task: Task } = $props();

  function clone(t: Task): Task {
    return JSON.parse(JSON.stringify($state.snapshot(t))) as Task;
  }

  /* The panel edits a local draft, seeded from the task it was opened with.
     App.svelte wraps this component in `{#key task.path}`, so choosing a
     different task remounts it with a fresh draft; capturing the initial value
     here is therefore deliberate. */
  // svelte-ignore state_referenced_locally
  let draft = $state<Task>(clone(task));
  // svelte-ignore state_referenced_locally
  let dueText = $state(task.due ? formatLong(task.due) : "");

  /* Seeding it is not enough on its own, though. The draft used to be left
     alone from then on, which kept an edit in flight safe from every vault
     reload but also let it go stale: tick the checkbox in the list while this
     panel is open and the draft still said "todo", so closing the panel wrote
     that back and undid the completion.

     So the draft follows the task for every field you have *not* edited here.
     This set is what tells the two apart. It empties once a save has been
     sent, at which point the whole draft is in sync again. */
  type Field = "title" | "status" | "priority" | "due" | "tags" | "description";
  let edited = new Set<Field>();

  let tagInput = $state("");
  let titleEl = $state<HTMLTextAreaElement | undefined>();
  /* Open straight into preview when the description is a checklist: the point
     of those boxes is to tick them, and raw `- [ ]` source cannot be. */
  // svelte-ignore state_referenced_locally
  let showPreview = $state(checklistProgress(task.description) !== null);
  let saveTimer: ReturnType<typeof setTimeout> | undefined;

  // -- Resizing --------------------------------------------------------------

  const MIN_WIDTH = 300;
  /** Never let the panel squeeze the list below this. */
  const MIN_LIST_WIDTH = 380;

  // svelte-ignore state_referenced_locally
  let width = $state(store.settings.detail_width);
  let resizing = $state(false);
  let viewport = $state(typeof window === "undefined" ? 1280 : window.innerWidth);

  function clamp(px: number, vw: number): number {
    return Math.max(MIN_WIDTH, Math.min(px, Math.max(MIN_WIDTH, vw - MIN_LIST_WIDTH)));
  }

  // Re-clamp when the window shrinks, so a wide panel saved on a big screen
  // cannot swallow the whole list on a small one.
  const applied = $derived(clamp(width, viewport));

  function onResize() {
    viewport = window.innerWidth;
  }

  function startResize(event: PointerEvent) {
    (event.currentTarget as HTMLElement).setPointerCapture(event.pointerId);
    resizing = true;
    event.preventDefault();
  }

  function moveResize(event: PointerEvent) {
    if (!resizing) return;
    width = clamp(Math.round(window.innerWidth - event.clientX), window.innerWidth);
  }

  function endResize(event: PointerEvent) {
    if (!resizing) return;
    resizing = false;
    (event.currentTarget as HTMLElement).releasePointerCapture(event.pointerId);
    // Persist once, on release -- not on every pointer move.
    store.updateSettings({ detail_width: applied });
  }

  /** Keyboard equivalent, so the panel is not mouse-only. */
  function resizeKey(event: KeyboardEvent) {
    const step = event.shiftKey ? 64 : 16;
    if (event.key === "ArrowLeft") width = clamp(applied + step, viewport);
    else if (event.key === "ArrowRight") width = clamp(applied - step, viewport);
    else if (event.key === "Home") width = 380;
    else return;
    event.preventDefault();
    store.updateSettings({ detail_width: clamp(width, viewport) });
  }

  function resetWidth() {
    width = 380;
    store.updateSettings({ detail_width: 380 });
  }

  // Don't lose a debounced edit when the panel closes or switches tasks.
  $effect(() => () => {
    if (saveTimer !== undefined) flush();
  });

  /* `task` is the store's live copy, so this reruns whenever it changes --
     the checkbox in the list, an undo, the watcher picking up an edit on disk.
     Fields you have touched here are left alone; the rest follow. */
  $effect(() => {
    // Read field by field so this depends on the values, not just on the store
    // handing back a fresh object...
    const live = clone(task);
    // ...and write inside untrack, so the draft's own values never feed back
    // in and retrigger this.
    untrack(() => {
      if (!edited.has("title")) draft.title = live.title;
      if (!edited.has("status")) {
        draft.status = live.status;
        draft.completed = live.completed;
      }
      if (!edited.has("priority")) draft.priority = live.priority;
      if (!edited.has("due") && live.due !== draft.due) {
        draft.due = live.due;
        dueText = live.due ? formatLong(live.due) : "";
      }
      if (!edited.has("tags")) draft.tags = live.tags;
      if (!edited.has("description")) draft.description = live.description;

      // Never edited here, always the file's own: adopting them keeps a later
      // save pointing at the right file.
      draft.id = live.id;
      draft.path = live.path;
      draft.archived = live.archived;
      draft.adopted = live.adopted;
      draft.conflicted = live.conflicted;
    });
  });

  /* marked emits task-list checkboxes as `disabled`. Strip that so they can be
     ticked: the click handler below rewrites the source line, so the file stays
     the source of truth rather than the DOM. */
  const rendered = $derived(
    draft.description.trim()
      ? (marked.parse(draft.description, { async: false }) as string).replace(
          /(<input[^>]*?)\sdisabled(?:="[^"]*")?/g,
          "$1"
        )
      : ""
  );

  const progress = $derived(checklistProgress(draft.description));

  /** Delegated: map a clicked checkbox to its index among all of them. */
  function onChecklistClick(event: MouseEvent) {
    const target = event.target as HTMLElement | null;
    if (!(target instanceof HTMLInputElement) || target.type !== "checkbox") return;

    const container = event.currentTarget as HTMLElement;
    const boxes = [...container.querySelectorAll('input[type="checkbox"]')];
    const index = boxes.indexOf(target);
    if (index < 0) return;

    draft.description = toggleChecklistItem(draft.description, index);
    edited.add("description");
    flush();
  }

  const suggestions = $derived(
    tagInput.trim()
      ? store.tags
          .map((t) => t.name)
          .filter((n) => n.includes(tagInput.trim().toLowerCase()) && !draft.tags.includes(n))
          .slice(0, 5)
      : []
  );

  /* Grow the title box to fit its content.
   *
   *  CSS `field-sizing: content` would do this natively, but WebKitGTK does
   *  not implement it, so on Linux the box stayed one row tall and clipped the
   *  title -- the one field that must never be cut off. */
  function autogrow() {
    const el = titleEl;
    if (!el) return;
    el.style.height = "auto";
    el.style.height = `${el.scrollHeight}px`;
  }

  // Runs after the DOM updates, so it also sizes correctly on open and
  // whenever the title changes from elsewhere.
  $effect(() => {
    draft.title;
    autogrow();
  });

  /** A title is a single line by definition: the frontmatter stores it as a
   *  YAML scalar, which cannot hold a raw newline. Wrap visually, never
   *  actually break. */
  function onTitleInput() {
    if (/[\r\n]/.test(draft.title)) {
      draft.title = draft.title.replace(/[\r\n]+/g, " ");
    }
    autogrow();
    scheduleSave("title");
  }

  function titleKeydown(event: KeyboardEvent) {
    if (event.key === "Enter") {
      // Commit rather than insert a newline.
      event.preventDefault();
      (event.currentTarget as HTMLTextAreaElement).blur();
    }
  }

  function scheduleSave(field: Field) {
    edited.add(field);
    clearTimeout(saveTimer);
    saveTimer = setTimeout(flush, 450);
  }

  async function flush() {
    clearTimeout(saveTimer);
    if (!draft.title.trim()) return;
    // Nothing was edited here, so there is nothing this panel should write.
    // Blur and close both call through to here on a panel you only read.
    if (edited.size === 0) return;

    // Cleared before the await, not after: anything you type while the save is
    // in flight re-marks its own field rather than being dropped.
    edited.clear();
    const saved = await store.save(draft);
    if (saved) {
      draft.id = saved.id;
      draft.path = saved.path;
      draft.adopted = false;
    }
  }

  function close() {
    flush();
    store.openPath = null;
  }

  /* Settling a conflict rewrites the notes, so anything half-typed here would
     be written back over the resolution a moment later. Flushing first, then
     taking the file's answer as the new draft, is what keeps the two in step.
     Preview goes off as well: the markers are only readable as source. */
  async function settle(keep: "ours" | "theirs" | "both") {
    await flush();
    const saved = await store.resolveConflict(draft.path, keep);
    if (saved) {
      draft.description = saved.description;
      draft.conflicted = false;
      edited.delete("description");
    }
  }

  function setStatus(status: Status, event: MouseEvent) {
    if (status === "done" && draft.status !== "done") confetti(event.currentTarget as Element);
    draft.status = status;
    draft.completed = status === "done" ? todayISO() : null;
    scheduleSave("status");
  }

  function setPriority(priority: Priority) {
    draft.priority = draft.priority === priority ? "none" : priority;
    scheduleSave("priority");
  }

  function setDue(iso: string | null) {
    draft.due = iso;
    dueText = iso ? formatLong(iso) : "";
    scheduleSave("due");
  }

  /** Commit whatever the user typed into the deadline box. */
  function commitDue() {
    const raw = dueText.trim();
    if (!raw) {
      setDue(null);
      return;
    }
    const iso = matchDate(raw);
    if (iso) {
      setDue(iso);
    } else {
      // Unparseable: snap back rather than silently keep a bogus deadline.
      dueText = draft.due ? formatLong(draft.due) : "";
      store.notify(`Couldn't read "${raw}" as a date`);
    }
  }

  function addTag(name: string) {
    const clean = name.trim().replace(/^#/, "").toLowerCase();
    if (clean && !draft.tags.includes(clean)) {
      draft.tags.push(clean);
      scheduleSave("tags");
    }
    tagInput = "";
  }

  function removeTag(name: string) {
    draft.tags = draft.tags.filter((t) => t !== name);
    scheduleSave("tags");
  }

  function tagKeydown(event: KeyboardEvent) {
    if (event.key === "Enter" || event.key === "," || event.key === "Tab") {
      if (tagInput.trim()) {
        event.preventDefault();
        addTag(suggestions[0] && event.key === "Tab" ? suggestions[0] : tagInput);
      }
    } else if (event.key === "Backspace" && !tagInput && draft.tags.length) {
      removeTag(draft.tags[draft.tags.length - 1]);
    }
  }

  async function openInEditor() {
    try {
      await openPath(await api.absolutePath(draft.path));
    } catch (e) {
      store.notify(String(e));
    }
  }

  async function revealFile() {
    try {
      await revealItemInDir(await api.absolutePath(draft.path));
    } catch (e) {
      store.notify(String(e));
    }
  }

  /* Groundwork for handing a task to an agent. Until there's an integration to
     call, the useful version of "run this with an agent" is composing the
     prompt and putting it on the clipboard. */
  async function copyAgentPrompt() {
    const lines = [`Task: ${draft.title}`];
    if (draft.due) lines.push(`Deadline: ${draft.due}`);
    if (draft.priority !== "none") lines.push(`Priority: ${draft.priority}`);
    if (draft.tags.length) lines.push(`Tags: ${draft.tags.join(", ")}`);
    if (draft.path) lines.push(`Source file: ${await api.absolutePath(draft.path).catch(() => draft.path)}`);
    if (draft.description.trim()) lines.push("", "Details:", draft.description.trim());
    lines.push("", "Please carry this out. When it's done, set `status: done` in the file's frontmatter.");

    try {
      await navigator.clipboard.writeText(lines.join("\n"));
      store.notify("Agent prompt copied to the clipboard");
    } catch {
      store.notify("Could not reach the clipboard");
    }
  }

  async function remove() {
    await store.remove(draft);
  }
</script>

<svelte:window onresize={onResize} />

<!-- The slide lives on the host in App.svelte, not here: this element is
     recreated whenever you pick a different task, and a transition on it would
     play an outro and an intro at the same time. -->
<aside class="panel" class:resizing style="width: {applied}px">
  <!-- A focusable `separator` is the WAI-ARIA window-splitter pattern: with
       aria-valuenow/min/max it is a widget, not decoration, and the arrow keys
       below drive it. Svelte's rule does not model that case. -->
  <!-- svelte-ignore a11y_no_noninteractive_element_interactions -->
  <!-- svelte-ignore a11y_no_noninteractive_tabindex -->
  <div
    class="grip"
    role="separator"
    aria-orientation="vertical"
    aria-label="Resize the details panel"
    aria-valuenow={applied}
    aria-valuemin={MIN_WIDTH}
    aria-valuemax={Math.max(MIN_WIDTH, viewport - MIN_LIST_WIDTH)}
    tabindex="0"
    onpointerdown={startResize}
    onpointermove={moveResize}
    onpointerup={endResize}
    onpointercancel={endResize}
    ondblclick={resetWidth}
    onkeydown={resizeKey}
  ></div>

  <header>
    <div class="statusgroup" role="group" aria-label="Status">
      {#each [["todo", "To do"], ["doing", "Doing"], ["done", "Done"]] as [value, label] (value)}
        <button
          class="seg"
          class:on={draft.status === value}
          data-s={value}
          onclick={(e) => setStatus(value as Status, e)}
        >
          {label}
        </button>
      {/each}
    </div>
    <button class="btn icon" onclick={close} aria-label="Close details" title="Close (Esc)">
      <Icon name="x" />
    </button>
  </header>

  <div class="scroll">
    {#if draft.conflicted}
      <div class="notice conflict">
        <Icon name="alert" size={14} />
        <div class="noticebody">
          <span>
            Two devices edited these notes at once. Both versions are kept below,
            between <code>&lt;&lt;&lt;</code> and <code>&gt;&gt;&gt;</code> markers — keep one, or
            keep both and tidy up.
          </span>
          <div class="fixes">
            <button onclick={() => settle("both")}>Keep both</button>
            <button onclick={() => settle("ours")}>Keep this device's</button>
            <button onclick={() => settle("theirs")}>Keep the other's</button>
          </div>
        </div>
      </div>
    {/if}

    {#if draft.adopted}
      <div class="notice">
        <Icon name="alert" size={14} />
        <span>This file was written outside the app. Editing it here adds the standard frontmatter.</span>
      </div>
    {/if}

    <textarea
      class="title"
      use:undoable
      bind:this={titleEl}
      bind:value={draft.title}
      oninput={onTitleInput}
      onkeydown={titleKeydown}
      onblur={flush}
      rows="1"
      placeholder="Task title"
      aria-label="Task title"
    ></textarea>

    <div class="field-row">
      <span class="flabel"><Icon name="calendar" size={13} />Deadline</span>
      <div class="dueedit">
        <input
          use:undoable
          bind:value={dueText}
          onblur={commitDue}
          onkeydown={(e) => e.key === "Enter" && (e.currentTarget as HTMLInputElement).blur()}
          placeholder="No deadline — try “friday” or “15 sep”"
          aria-label="Deadline"
        />
        <div class="quick">
          <button onclick={() => setDue(todayISO())}>Today</button>
          <button onclick={() => setDue(toISO(addDays(new Date(), 1)))}>Tomorrow</button>
          <button onclick={() => setDue(toISO(addDays(new Date(), 7)))}>Next week</button>
          {#if draft.due}
            <button class="clear" onclick={() => setDue(null)}>Clear</button>
          {/if}
        </div>
      </div>
    </div>

    <div class="field-row">
      <span class="flabel"><Icon name="flag" size={13} />Priority</span>
      <div class="prios">
        {#each PRIORITIES.filter((p) => p !== "none") as p (p)}
          <button
            class="prio"
            class:on={draft.priority === p}
            data-p={p}
            onclick={() => setPriority(p)}
          >
            <span class="pdot"></span>{PRIORITY_LABEL[p]}
          </button>
        {/each}
      </div>
    </div>

    <div class="field-row">
      <span class="flabel"><Icon name="tag" size={13} />Tags</span>
      <div class="tagedit">
        <div class="chips">
          {#each draft.tags as tag (tag)}
            <span class="tag" style={tagStyle(tag)}>
              {tag}
              <button class="tagx" onclick={() => removeTag(tag)} aria-label={`Remove tag ${tag}`}>
                <Icon name="x" size={10} stroke={2.5} />
              </button>
            </span>
          {/each}
          <input
            use:undoable
            bind:value={tagInput}
            onkeydown={tagKeydown}
            onblur={() => tagInput.trim() && addTag(tagInput)}
            placeholder={draft.tags.length ? "" : "Add a tag"}
            aria-label="Add a tag"
          />
        </div>
        {#if suggestions.length}
          <div class="suggest">
            {#each suggestions as s (s)}
              <!-- Keep the focus in the box: blurring it first would commit the
                   half-typed tag and take this button out of the DOM before the
                   click ever landed on it. -->
              <button onmousedown={(e) => e.preventDefault()} onclick={() => addTag(s)}>#{s}</button>
            {/each}
          </div>
        {/if}
      </div>
    </div>

    <div class="desc">
      <div class="deschead">
        <span class="flabel">Description</span>
        {#if progress}
          <span class="progress" class:complete={progress.done === progress.total}>
            <Icon name="check" size={11} stroke={3} />
            {progress.done}/{progress.total}
          </span>
        {/if}
        <span class="grow"></span>
        <button
          class="btn"
          onclick={() => (showPreview = !showPreview)}
          disabled={!draft.description.trim()}
        >
          <Icon name={showPreview ? "edit" : "eye"} size={13} />
          {showPreview ? "Edit" : "Preview"}
        </button>
      </div>
      {#if showPreview}
        <!-- svelte-ignore a11y_click_events_have_key_events -->
        <!-- svelte-ignore a11y_no_static_element_interactions -->
        <div class="rendered" onclick={onChecklistClick}>{@html rendered}</div>
      {:else}
        <textarea
          class="body"
          use:undoable
          bind:value={draft.description}
          oninput={() => scheduleSave("description")}
          onblur={flush}
          placeholder="Notes, links, checklists — plain markdown, stored in the file body."
          aria-label="Description"
        ></textarea>
      {/if}
    </div>
  </div>

  <footer>
    <button class="btn agent" onclick={copyAgentPrompt} title="Copy a ready-made prompt for an AI agent">
      <Icon name="sparkles" size={14} />
      Agent prompt
    </button>
    <div class="grow"></div>
    {#if draft.archived}
      <button class="btn" onclick={() => store.restore(draft)} title="Move this task back out of archive/">
        <Icon name="restore" size={14} />
        Restore
      </button>
    {/if}
    {#if draft.path}
      <button class="btn icon" onclick={openInEditor} title="Open the markdown file" aria-label="Open the markdown file">
        <Icon name="external" size={14} />
      </button>
      <button class="btn icon" onclick={revealFile} title="Show in {FILE_MANAGER}" aria-label="Show in {FILE_MANAGER}">
        <Icon name="folder" size={14} />
      </button>
      {#if !draft.archived}
        <button
          class="btn icon"
          onclick={() => store.archiveTask(draft)}
          title="Archive this task"
          aria-label="Archive this task"
        >
          <Icon name="archive" size={14} />
        </button>
      {/if}
      <button class="btn icon danger" onclick={remove} title="Delete task" aria-label="Delete task">
        <Icon name="trash" size={14} />
      </button>
    {/if}
  </footer>
</aside>

<style>
  .panel {
    position: relative;
    flex: none;
    display: flex;
    flex-direction: column;
    border-left: 1px solid var(--border);
    background: var(--surface);
    box-shadow: -12px 0 32px -24px rgba(0, 0, 0, 0.5);
  }

  /* A wide-enough hit area straddling the border, without the border itself
     moving or the layout shifting. */
  .grip {
    position: absolute;
    left: -3px;
    top: 0;
    bottom: 0;
    width: 7px;
    z-index: 5;
    cursor: col-resize;
    touch-action: none;
  }
  .grip::after {
    content: "";
    position: absolute;
    inset: 0 3px;
    background: var(--accent);
    opacity: 0;
    transition: opacity 120ms var(--ease);
  }
  .grip:hover::after,
  .grip:focus-visible::after,
  .panel.resizing .grip::after {
    opacity: 1;
  }
  .grip:focus-visible { outline: none; }

  /* Text selection while dragging looks broken; the pointer capture keeps the
     drag itself working. */
  .panel.resizing { user-select: none; }

  header {
    display: flex;
    align-items: center;
    gap: 8px;
    padding: 10px 10px 10px 14px;
    border-bottom: 1px solid var(--border);
  }

  .statusgroup {
    display: flex;
    gap: 2px;
    padding: 2px;
    border-radius: var(--radius-sm);
    background: var(--surface-2);
  }
  .seg {
    height: 25px;
    padding: 0 11px;
    border-radius: 6px;
    font-size: 12.5px;
    font-weight: 600;
    color: var(--text-faint);
    transition: background 120ms var(--ease), color 120ms var(--ease);
  }
  .seg:hover { color: var(--text); }
  .seg.on { background: var(--surface); color: var(--text); box-shadow: var(--shadow-sm); }
  .seg.on[data-s="doing"] { color: var(--p-medium); }
  .seg.on[data-s="done"] { color: var(--p-low); }

  .scroll {
    flex: 1;
    overflow-y: auto;
    padding: 16px 18px 24px;
    display: flex;
    flex-direction: column;
    gap: 16px;
  }

  .notice {
    display: flex;
    gap: 8px;
    padding: 9px 11px;
    border-radius: var(--radius-sm);
    font-size: 12.5px;
    line-height: 1.45;
    color: color-mix(in srgb, var(--today) 80%, var(--text));
    background: color-mix(in srgb, var(--today) 13%, transparent);
  }
  .notice.conflict {
    color: color-mix(in srgb, var(--p-urgent) 82%, var(--text));
    background: color-mix(in srgb, var(--p-urgent) 12%, transparent);
  }
  .noticebody { display: flex; flex-direction: column; gap: 8px; }
  .notice code {
    font-size: 11.5px;
    padding: 0 3px;
    border-radius: 3px;
    background: color-mix(in srgb, var(--text) 10%, transparent);
  }
  .fixes { display: flex; flex-wrap: wrap; gap: 6px; }
  .fixes button {
    padding: 4px 9px;
    border-radius: var(--radius-sm);
    border: 1px solid color-mix(in srgb, var(--p-urgent) 35%, transparent);
    background: var(--surface);
    color: var(--text);
    font-size: 12px;
    font-weight: 550;
  }
  .fixes button:hover { border-color: var(--p-urgent); color: var(--p-urgent); }

  textarea {
    width: 100%;
    resize: none;
    font-family: inherit;
  }

  .title {
    font-size: 20px;
    font-weight: 650;
    line-height: 1.35;
    letter-spacing: -0.015em;
    /* Height is driven by autogrow() above, not by `field-sizing`, which
       WebKitGTK does not support. overflow:hidden stops a scrollbar flashing
       during the measure-then-set step. */
    overflow: hidden;
    min-height: 1.35em;
  }
  .title::placeholder { color: var(--text-faint); }
  /* No wrapper around this one, and no border to colour: the autogrow measure
     sets height from scrollHeight, which a border would leave short. So the
     title keeps a ring -- set wider than the default, since with no background
     behind it a tight outline reads as a box drawn round the words. */
  .title:focus-visible {
    outline: 2px solid color-mix(in srgb, var(--accent) 60%, transparent);
    outline-offset: 5px;
    border-radius: var(--radius-sm);
  }

  .field-row {
    display: flex;
    align-items: flex-start;
    gap: 12px;
  }

  .flabel {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    width: 84px;
    flex: none;
    padding-top: 7px;
    font-size: 12px;
    font-weight: 600;
    color: var(--text-faint);
  }

  .dueedit, .tagedit { flex: 1; min-width: 0; }

  .dueedit input {
    width: 100%;
    height: 30px;
    padding: 0 9px;
    border-radius: var(--radius-sm);
    background: var(--surface-2);
    border: 1px solid transparent;
    font-size: 13px;
    transition: border-color 120ms var(--ease), background 120ms var(--ease),
      box-shadow 120ms var(--ease);
  }
  .dueedit input:focus {
    border-color: var(--accent);
    background: var(--surface);
    box-shadow: var(--focus-ring);
  }

  .quick {
    display: flex;
    flex-wrap: wrap;
    gap: 4px;
    margin-top: 6px;
  }
  .quick button {
    height: 22px;
    padding: 0 9px;
    border-radius: 99px;
    font-size: 11.5px;
    font-weight: 600;
    color: var(--text-dim);
    background: var(--surface-2);
    transition: background 110ms var(--ease), color 110ms var(--ease);
  }
  .quick button:hover { background: var(--accent-soft); color: var(--accent); }
  .quick .clear:hover { background: color-mix(in srgb, var(--p-urgent) 14%, transparent); color: var(--p-urgent); }

  .prios { display: flex; flex-wrap: wrap; gap: 4px; padding-top: 3px; }
  .prio {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    height: 26px;
    padding: 0 10px;
    border-radius: 99px;
    font-size: 12px;
    font-weight: 600;
    color: var(--text-dim);
    background: var(--surface-2);
    transition: background 120ms var(--ease), color 120ms var(--ease);
  }
  .pdot { width: 7px; height: 7px; border-radius: 99px; background: currentColor; opacity: 0.85; }
  .prio[data-p="urgent"] { --pc: var(--p-urgent); }
  .prio[data-p="high"]   { --pc: var(--p-high); }
  .prio[data-p="medium"] { --pc: var(--p-medium); }
  .prio[data-p="low"]    { --pc: var(--p-low); }
  .prio:hover { color: var(--pc); }
  .prio.on { background: color-mix(in srgb, var(--pc) 16%, transparent); color: var(--pc); }

  .chips {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 5px;
    min-height: 30px;
    padding: 4px 8px;
    border-radius: var(--radius-sm);
    background: var(--surface-2);
    border: 1px solid transparent;
  }
  .chips:focus-within {
    border-color: var(--accent);
    background: var(--surface);
    box-shadow: var(--focus-ring);
  }
  .chips input { flex: 1; min-width: 80px; height: 20px; font-size: 13px; }

  .tagx {
    display: flex;
    margin-right: -3px;
    opacity: 0.6;
    color: inherit;
  }
  .tagx:hover { opacity: 1; }

  .suggest { display: flex; flex-wrap: wrap; gap: 4px; margin-top: 5px; }
  .suggest button {
    height: 21px;
    padding: 0 8px;
    border-radius: 99px;
    font-size: 11.5px;
    font-weight: 600;
    color: var(--text-dim);
    background: var(--surface-2);
  }
  .suggest button:hover { color: var(--accent); background: var(--accent-soft); }

  .desc { display: flex; flex-direction: column; gap: 7px; }
  .deschead { display: flex; align-items: center; gap: 8px; }
  .deschead .grow { flex: 1; }

  .progress {
    display: inline-flex;
    align-items: center;
    gap: 3px;
    height: 18px;
    padding: 0 7px;
    border-radius: 99px;
    font-size: 10.5px;
    font-weight: 700;
    font-variant-numeric: tabular-nums;
    color: var(--text-dim);
    background: var(--surface-2);
  }
  .progress.complete { color: var(--p-low); background: color-mix(in srgb, var(--p-low) 16%, transparent); }
  .deschead .flabel { width: auto; padding-top: 0; }
  .deschead .btn { height: 26px; font-size: 12px; }
  .deschead .btn:disabled { opacity: 0.4; cursor: default; }

  .body {
    min-height: 180px;
    padding: 10px 11px;
    border-radius: var(--radius-sm);
    background: var(--surface-2);
    border: 1px solid transparent;
    font-size: 13.5px;
    line-height: 1.6;
  }
  .body:focus {
    border-color: var(--accent);
    background: var(--surface);
    box-shadow: var(--focus-ring);
  }

  .rendered {
    min-height: 180px;
    padding: 10px 11px;
    border-radius: var(--radius-sm);
    background: var(--surface-2);
    font-size: 13.5px;
    line-height: 1.6;
    user-select: text;
  }
  .rendered :global(h1), .rendered :global(h2), .rendered :global(h3) {
    font-size: 15px;
    margin: 14px 0 6px;
  }
  .rendered :global(p) { margin: 0 0 10px; }
  .rendered :global(ul), .rendered :global(ol) { margin: 0 0 10px; padding-left: 20px; }
  .rendered :global(li) { margin-bottom: 3px; }
  .rendered :global(li:has(> input[type="checkbox"])) { list-style: none; margin-left: -18px; }
  .rendered :global(input[type="checkbox"]) {
    appearance: none;
    width: 14px;
    height: 14px;
    margin: 0 7px 0 0;
    vertical-align: -2px;
    border: 1.75px solid var(--border-strong);
    border-radius: 4px;
    cursor: pointer;
    transition: background 130ms var(--ease), border-color 130ms var(--ease);
  }
  .rendered :global(input[type="checkbox"]:hover) { border-color: var(--accent); }
  .rendered :global(input[type="checkbox"]:checked) {
    background: linear-gradient(135deg, var(--accent), var(--accent-2))
      no-repeat center / 10px 10px;
    border-color: transparent;
    background-image:
      url("data:image/svg+xml;charset=utf-8,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 24 24' fill='none' stroke='white' stroke-width='4' stroke-linecap='round' stroke-linejoin='round'%3E%3Cpath d='M20 6 9 17l-5-5'/%3E%3C/svg%3E"),
      linear-gradient(135deg, var(--accent), var(--accent-2));
    background-size: 10px 10px, 100% 100%;
    background-position: center, center;
    background-repeat: no-repeat, no-repeat;
  }
  .rendered :global(a) { color: var(--accent); }
  .rendered :global(code) {
    font-size: 12.5px;
    padding: 1px 5px;
    border-radius: 5px;
    background: var(--surface);
    border: 1px solid var(--border);
  }
  .rendered :global(pre) {
    padding: 10px;
    border-radius: var(--radius-sm);
    background: var(--surface);
    border: 1px solid var(--border);
    overflow-x: auto;
  }
  .rendered :global(pre code) { border: 0; padding: 0; background: none; }
  .rendered :global(blockquote) {
    margin: 0 0 10px;
    padding-left: 11px;
    border-left: 3px solid var(--border-strong);
    color: var(--text-dim);
  }

  footer {
    display: flex;
    align-items: center;
    gap: 4px;
    padding: 9px 10px;
    border-top: 1px solid var(--border);
  }
  .grow { flex: 1; }
  .agent {
    color: var(--accent);
    font-size: 13px;
  }
  .agent:hover { background: var(--accent-soft); color: var(--accent); }
</style>
