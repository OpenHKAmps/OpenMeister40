# Preset manager

The two panes represent **app memories**. You can edit several destinations together on this device. It sends no MIDI. Duplicate a backup or a read-only library to make an editable copy.

## Import or create a memory

Choose **Library → Import** for a local file. A repeated name gets the first free suffix such as `(1)`. Both records remain available. To bring over a GrandMeister 36 library, review the [power positions](libraries.md#grandmeister-36-import) in the import dialog.

New APP slots start on Clean with Speaker Off, effects off and Delay Time at 51 ms. Gain, Volume and EQ start at 50%. **Empty preset** and **No name** are display labels for untitled slots. Existing libraries keep their settings and names.

## Export or delete a selection

Choose **Library → Select** and mark the memories you want.

- **Export** saves one `.gm40memory` per memory. On desktop and web, several memories download together as a ZIP. Extract the files before importing them. On iOS and Android, the app passes separate files to the share sheet. Numbers on the filenames preserve list order. The titles inside stay unchanged.
- For the original bytes of a hardware backup, use that memory’s **Export SysEx** menu item separately. The selection contains portable libraries only.
- **Delete** requires a selection of inactive, writable memories. Review the list before confirming. Each successful deletion leaves a protected recovery copy. If a later deletion fails, the message shows how many completed. Duplicate a recovery copy to edit it.

## Order whole memories

On the Library screen, drag the handle at the left of any memory. The active memory has a check mark in place of the handle and can also be dragged. Use **Move up** or **Move down** in a memory's menu for keyboard access. The order belongs to the local catalog. Sorting keeps the same active memory, leaves the underlying library and backup records untouched, and survives reopening. A conflicting reorder in a different window is rejected.

Deleting a writable memory leaves a protected recovery copy in the list. Duplicate that copy to restore it as an editable library. Recovery copies and read-only libraries cannot be deleted through this screen.

Rename and Delete follow the selected memory through a reorder. If someone edits or removes it while the dialog is open, reopen the menu. If saving a replacement selection fails during deletion, the original stays active and a recovery copy may already be visible.

## Store an APP tone

Tap **STORE**, use the arrows to preview a destination, then tap the displayed preset number or the desired A–D button in that bank. Tap **STORE** again to cancel. Editing a knob cancels the pending choice. If you edit while a save is finishing, the slot receives the earlier snapshot and the newer edit remains in the editor. Store again to save that edit.

## Build a set

1. In Library, open **Manage** on an editable memory. Use **Choose destination…** to switch to another editable memory or **Empty memory** to name a new blank draft. Existing drafts retain their own changes and undo histories. A dot in the destination menu marks unsaved work.
2. Use **Choose source…** on the left. Drag a preset onto a destination row. On a touch screen, hold the row before dragging. A tap on the source followed by a tap on the destination also works. On narrow screens use the **Source** arrow to reach the other list.
3. Change sources to combine presets from several libraries. The manager keeps the copies already staged. A copy replaces just the chosen slot. For an occupied slot, review the current and incoming names. Cancel keeps the source selected so you can choose another destination. Dragging within the destination moves an entry and shifts the intervening entries.
4. For distant slots, use the destination row menu's **Copy to…** or **Move to…**. Slot numbers run from 1 through 128. Search includes the number, preset name and artist credit.
5. **Undo** reverses one operation in the visible destination. **Discard** abandons all pending drafts after confirmation. **Save** lists existing destinations before changing them. **Save As** (the disk and pencil button) creates a separate memory from the current destination, leaving its original intact. Other pending destinations are still included in that save.

The source pane reads original presets from when the manager opened. If two drafts exchange presets, both copies preserve the original records, including their credits and archive precision. **Save As** carries over the destination’s active slot. Destination names may repeat. The confirmation identifies existing destinations by their one-based position as well as name. When leaving Manage, choose **Save** in that dialog to apply the listed updates immediately. If a save fails, the editor stays open.

The app saves one memory at a time, with the current destination last. If a write fails, earlier saves remain on disk. Retrying writes the remaining drafts. Discarding after a partial failure drops only the pending edits. A stale destination is rejected to protect changes made elsewhere.

Use **Compare** on a destination row to see its differences from the same slot on the left. Tap another source row first to compare against that particular entry. Compare shows single-step differences for Delay Time and all 11 levels, even when rounded percentages match. Modulation type and rate appear separately. It excludes names, authors and other metadata.

For a full-resolution comparison of saved libraries, return to **Library** and choose **Compare with active** from another memory’s menu. [The Deluxe 40 report](../lib/library/comparison.dart) compares all 128 slots at stored preset resolution, including preset names and authors. It checks reserved bits when both sides retain raw reports. Unsaved drafts and fractional archive differences within a single device step are excluded.

## Fixed bank semantics

| Action | Draft change |
| --- | --- |
| Rename | Edit the name or artist credit independently. Clear the artist field to remove a credit. |
| Duplicate | Insert a copy immediately below and shift later entries down. Named presets gain the suffix ` - Copy`. |
| Insert above / below | Insert a fresh empty entry and shift later entries down. |
| Empty | Replace one entry with an empty preset without moving any other entries. |
| Delete | Shift following entries up and append one empty entry. |

Insertion asks before dropping an occupied last slot. Only an empty draft slot or an exact, unnamed and uncredited default skips the prompt. A fractional change can matter even when the display still reads **Empty preset**. The last row disables Duplicate and both Insert actions.

## Verification boundary

The [manufacturer's demonstration](https://www.youtube.com/watch?v=ireQX5ht8kk&t=175s) shows two independent panes, title and navigation labels, drag-and-drop and source switching. [The row menu at 5:04](https://www.youtube.com/watch?v=ireQX5ht8kk&t=304s) shows the first six actions. The footage does not establish all edge cases, including insertion into a full bank or dropping on a populated slot. The [installed app’s handlers](research.md#library-actions) give additional evidence. The rules above describe OpenMeister. Search, undo, numeric destinations, narrow-screen navigation, per-row comparison, Save As and independent multi-draft retention are local additions.

The draft stores original records by memory and slot. Saving resolves those references via the catalog, avoiding round trips through seven-bit controller values. See [the draft model](../lib/library/draft.dart), [manager](../lib/ui/library_view.dart) [widget tests](../test/library_view_test.dart) and [disk round-trip tests](../test/draft_integration_test.dart).

On wide screens, tap **Manage** to reveal the additional tools. The anchored destination menu shows six actions at a time. Scroll it to reach Compare, Move and Copy. Compact screens keep the toolbar visible.
