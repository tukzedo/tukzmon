// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright © 2026 t00mietum (CryptogID: ปʬϝღถɔ4რఠΔթะ9ƾǝu)

#pragma once
#include <cstdint>
#include "rust/cxx.h"

namespace tukzmon {
struct Dialog;
std::int32_t run_dialog(Dialog &d, rust::Str snapshot);
void say_unreadable(rust::Str text);
// builds the window off screen and says which rows it greys, for the tests
rust::Vec<rust::String> greyed_rows(Dialog &d);
rust::Vec<rust::String> greyed_tips_without_why(Dialog &d);
rust::Vec<std::int32_t> graph_list_places(Dialog &d);
struct TabShown;
rust::Vec<TabShown> tabs_shown(Dialog &d);
rust::Vec<TabShown> tabs_after_move(Dialog &d, rust::Str pick, std::size_t from, std::size_t to);
rust::Vec<TabShown> tabs_picked(Dialog &d, rust::Str picks);
rust::Vec<rust::String> sections_after_move(Dialog &d, std::size_t from, std::size_t to);
rust::Vec<rust::String> tabs_by_key(Dialog &d, bool back, bool fromPage, bool pageKeys);
rust::Vec<rust::String> search_steps(Dialog &d);
rust::Vec<rust::String> section_tops(Dialog &d);
rust::Vec<rust::String> row_spots(Dialog &d);
rust::Vec<rust::String> colors_row_spots(Dialog &d);
rust::Vec<rust::String> tab_row_spots(Dialog &d, rust::Str tab);
rust::Vec<rust::String> list_cells(Dialog &d);
rust::Vec<rust::String> bottom_buttons(Dialog &d);
rust::Vec<rust::String> enter_on(Dialog &d, rust::Str button);
rust::Vec<rust::String> footer_keys(Dialog &d);
rust::Vec<rust::String> list_head_tips(Dialog &d);
rust::Vec<bool> apply_while_typing(Dialog &d, bool number);
rust::Vec<bool> teardown_while_typing(Dialog &d);
rust::Vec<rust::String> click_selects(Dialog &d);
rust::Vec<rust::String> click_aside_selects(Dialog &d);
rust::Vec<rust::String> boxes_as_typed(Dialog &d);
rust::Vec<rust::String> control_names(Dialog &d);
rust::Vec<rust::String> page_shades(Dialog &d, bool dark);
rust::Vec<rust::String> button_gaps(Dialog &d);
rust::Vec<rust::String> button_heights(Dialog &d);
rust::Vec<rust::String> page_heads(Dialog &d);
rust::Vec<rust::String> question_defaults(Dialog &d);
rust::Vec<rust::String> failure_boxes(Dialog &d);
rust::Vec<rust::String> picker_tips(Dialog &d);
rust::Vec<rust::String> tab_walk(Dialog &d, bool colors, std::size_t from, std::size_t to);
rust::Vec<rust::String> tab_chain(Dialog &d, rust::Str tab);
rust::Vec<rust::String> wheel_steps(Dialog &d);
rust::Vec<rust::String> wheel_focus(Dialog &d);
std::int32_t close_at(Dialog &d, rust::Str picks, std::int32_t scroll, rust::Str search);
rust::String opened_at(Dialog &d);
rust::Vec<rust::String> slider_clicks(Dialog &d);
rust::Vec<rust::String> window_fit(Dialog &d, rust::Str screens);
rust::Vec<rust::String> squeezed(Dialog &d, rust::Str screens);
rust::Vec<rust::String> page_scroll_bars(Dialog &d, rust::Str screens, std::int32_t points);
double empty_box_contrast(bool dark);
rust::Vec<std::int32_t> slider_accent_pixels();
rust::Vec<std::int32_t> chip_restyles(Dialog &d, rust::Str color);
rust::Vec<std::int32_t> refresh_churn(Dialog &d, rust::Str id, double number);
rust::Vec<double> refresh_micros(Dialog &d, std::size_t times);
rust::Vec<std::uint64_t> soak_heap(Dialog &d, std::size_t rounds, std::size_t every, double step);
rust::Vec<rust::String> woken_by_signal(Dialog &d);
rust::Vec<rust::String> exit_on_close(Dialog &d);
rust::Vec<rust::String> qt_warnings();
} // namespace tukzmon
