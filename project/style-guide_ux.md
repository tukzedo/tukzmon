<!-- markdownlint-disable MD007 -- Unordered list indentation -->
<!-- markdownlint-disable MD010 -- No hard tabs -->
<!-- markdownlint-disable MD033 -- No inline html -->
<!-- markdownlint-disable MD055 -- Table pipe style [Expected: leading_and_trailing; Actual: leading_only; Missing trailing pipe] -->
<!-- markdownlint-disable MD041 -- First line in a file should be a top-level heading -->
<!-- TOC ignore:true -->
# UX style guide

These are the rules for the settings window. They were taken from how it already behaves, and adjusted where it didn't agree with itself. The window is built from `core/src/settings.shcl` and `settings/src/qt.cpp`. When the window and this guide disagree, one of them is a bug. Where the window doesn't follow a rule yet, the [backlog](backlog.md) has an item. Layout and behavior are described in [design.md](design.md).

<!-- TOC ignore:true -->
## Table of contents

<!-- TOC -->

- [Window layout](#window-layout)
- [Groups and headings](#groups-and-headings)
- [Rows](#rows)
- [Choosing a control](#choosing-a-control)
- [Labels](#labels)
- [Tips](#tips)
- [Colors and themes](#colors-and-themes)
- [Buttons](#buttons)
- [Message boxes](#message-boxes)
- [Keyboard](#keyboard)
- [Wording](#wording)

<!-- /TOC -->

## Window layout

- The window has a tab list on the left, a page on the right, and a strip of buttons along the bottom.

- Tabs are General, Graphs, and Themes. Themes has 2 sub-tabs, Colors and Outline, which are indented under it in the tab list.
	- Each tab has one kind of setting. General has what every graph shares, Graphs has the list of graphs, and Themes has the looks.
	- Tab names are one word.

- The page and the tab list are a shade darker than the rest of the window. Whatever stays put while a page scrolls is the lighter shade, so that way the page reads as set in, and no rule is drawn between them. The lighter shade includes the theme Name row with its buttons over the sub-tabs, and the bottom strip.

- A page scrolls instead of growing. The window is as tall as its tallest tab needs, leaving out Colors, but never taller than the screen.

- Settings take effect at Apply or OK. An action such as Reset history takes effect when it's pressed, and Cancel doesn't undo it.

## Groups and headings

- Related rows go under a heading. The heading is bold text with a rule under it.

- On a page that has headings, every row is under one. A group of one row is fine.

- A heading doesn't repeat its tab's name.

- A heading is a noun or a short phrase in sentence case, without a colon. Examples are Size, Time axis, and Timespan.

- Misc is the last group on General, for a row that doesn't fit under any other heading, such as Disk drives or LAN and internet.

- Border px is under Size on General, next to Width px default. It isn't on Outline with the margins, because it's one width for every theme rather than a theme value.

- Groups are 22 px apart. The first group on a page doesn't have a gap above it.

- A row that only matters while a switch is on goes under that switch, and it's indented 16 px per level.
	- The switch comes first.
	- A short row that belongs with the row above it may go to that row's right, on the same line, through `same_line: true`, such as Hours and Minutes beside Days.
		- The line's name goes in the label column through `line_label`, such as "Max age in", and each row's own label is a capitalized word next to its box, such as Days, Hours, and Minutes.
	- While the switch is off, its rows are grayed. Their revert arrows stay live.

- A row that only makes sense in one mode, such as the Gradient colors, is hidden rather than grayed while another mode is picked.

## Rows

- A row is a label, a control, and a revert arrow, left to right.
	- A control that doesn't span the width, such as a checkbox, dropdown, number box, or color, has its arrow right after it rather than at the right edge. A slider or text box keeps the arrow at the right edge.
	- On a line of several boxes, each box has its own arrow right after it.

- The labels in a group line up. All number boxes share one width, so sliders end in one column.

- A slider is at least 180 px wide, as tall as the number box beside it, and its handle is as tall as the slider.

- The revert arrow is live only when the value differs from its default.
	- Its tip is "Back to the default." for one row, and "Back to the defaults." where it resets several.

- A row's default in `settings.shcl` is Default's value. The built-in themes may differ from it, but Default may not.

## Choosing a control

- A checkbox is for on or off. Its label names the thing, such as "Transparent" or "Keep across restarts", rather than a command.

- A dropdown is for picking one of several named options. Each graph's mode is radio buttons instead, through `shown_as: radio`, since Detailed and Gradient are both worth seeing at once.

- A slider with a number box is for a size or a time that is judged by eye, such as a width, a margin, or a sample time. The box takes any sane value, and `slider_range` sets how far the slider goes.
	- A range that spans decades uses `scale: log`, with detents at the values people pick.

- A number box alone is for a count that a slider would only get in the way of, such as days of history, or a value in a tight list such as the percentages on the Graphs tab.

- A text box is for a list typed by hand, like the graph order or the disk drives. It always has a tip that says the format.

## Labels

- Labels are in sentence case, without a colon or a period. Names such as CPU, GPU, I/O wait, and LAN keep their case. The graph for tukzmon itself is "tukzmon", in lower case.

- Graph names are CPU, Memory, GPU, GPU memory, Network, Swap, Zswap, Load, Disk, Temperature, Battery, Processes, and tukzmon. A per-graph row is the graph name and then the setting, such as "Memory width %".

- Call a graph a "graph" in any text that people see, rather than another word for it.

- Units follow the thing they measure, in short form, such as px, ms, and %. A unit that is a plain word follows "in", as "Max age in days".
	- A General row that each graph can take a share of says "default" after the unit, such as "Width px default" and "Sample ms default". Scale default follows the same rule, under both Time axis and Vertical axis.

- Write "and" instead of an ampersand.

## Tips

- Every control has a tip, and so does every color chip. Headings don't.

- A tip is made of whole sentences that end in a period. The first says what the setting does. Later ones give the range, a side effect, or an example.

- A tip is plain text. The window breaks it into lines of at most 70 characters, so don't add line breaks, apart from a blank line between paragraphs.

- Tips use contractions and digits, and call the thing by the same name the label does.

## Colors and themes

- Colors are in one section per graph, in the graph order. The section's heading is the graph name.

- Each section starts with its mode, Detailed or Gradient, on a line of its own above both columns.
	- The left column has the mode's colors. Detailed has a group named for how the series stack, such as "From the bottom up", "By owner", or "By state". Gradient has "By height" with Low, Medium, and High.
	- A graph with one series doesn't have a Detailed heading.
	- The right column is Background, with Border, Top, and Bottom.
	- Both columns start level with what the mode shows first.

- A color row is a label, a chip that opens the picker, and the hex value, then the revert arrow.
	- The revert arrow is right after the hex value, rather than at the column's edge, so it's plain which color it resets. The mode's revert arrow is after its last choice.
	- A color is labeled with the name of the series, as the hover tip shows it.
	- Low, Medium, High, Border, Top, and Bottom mean the same on every graph.

- A graph has a lead color, the one it reads as from across the room. Any 2 leads are at least 10 apart by CIEDE2000, except in the one-color themes and the one Default pair that design.md names.

- A theme is picked in the Name dropdown. When a color is changed after that, the name gets a "*" after it.
	- The theme buttons are Save, Save as..., Rename..., Delete, and Randomize, in that order.
	- Outline has the settings that all graphs share. Those are the margins, transparency, and the 2 checkboxes that put one border or one background over every graph's own.

## Buttons

- A button's text is in sentence case, and 1 or 2 words long.

- A button ends in "..." when it asks for more before it acts, such as Save as... and Rename.... A button that only asks for a confirmation, like Delete, doesn't get one.

- Every button with text is at least 12 px from its text to the frame across and 8 px over and under, so all buttons are one height.

- The bottom strip has Reset history on the left, under the pages. Cancel, Apply, and OK are on the right, with Cancel set a little apart from the other 2.

- OK saves and closes. Apply saves and stays. Cancel discards and closes.
	- Enter is OK and Esc is Cancel, even from inside a field. The exception is the search box, where the first Esc empties it.
	- Apply turns on as soon as a box is typed in.
	- The buttons have the accelerators Alt+C for Cancel, Alt+A for Apply, and Alt+O for OK. No other control in the window uses them.

- A button has a tip that says what it does in one sentence.

## Message boxes

- A question box's title is the action, such as "Delete theme" or "Reset history". Its text asks the question, naming the thing.

- A question that can't be undone has No as its default button.

- A failure box's title says what didn't happen, as "Settings weren't saved" or "History wasn't reset". The text gives the reason. If the failure left everything as it was, the last line says so.

- A box that asks for text has the action as its title and "Name:" as its label.

## Keyboard

- Tab goes through the controls in the order they're drawn, including after a graph or a section is moved.

- Ctrl+Tab and Ctrl+Shift+Tab, and Ctrl+PgDn and Ctrl+PgUp, step through the pages. Themes itself isn't a stop, since it only shows one of its sub-tabs.

- In the graph list, Up and Down on a graph's grip move it.

- Ctrl+F goes to the search box with its text selected. In the box, Up and Down move through the results, and Enter opens the one picked. Esc empties the box, and only an Esc in an empty box cancels.

## Wording

- Text is ASCII. The ellipsis is 3 dots.

- Text uses contractions where a person would use them, digits for numbers, and the Oxford comma.

- Say what a thing does rather than how it's built. "Panel", "graph", "item", and "history" are the terms, and each means one thing.
