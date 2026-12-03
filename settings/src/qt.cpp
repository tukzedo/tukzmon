// SPDX-License-Identifier: LGPL-2.1-or-later
// Copyright © 2026 t00mietum (CryptogID: ปʬϝღถɔ4რఠΔթะ9ƾǝu)

// The settings window in Qt Widgets. Rows come from settings.shcl through the
// Rust side, and every change goes back there, so this file only lays out
// controls and copies state onto them. It follows SilkTerm's dialog, with tabs
// down the left, a revert arrow per row, and Cancel, Apply, and OK.

#include "tukzmon-settings/src/qt.h"
#include "tukzmon-settings/src/bridge.rs.h"

#include <QAbstractItemView>
#include <QAccessible>
#include <QApplication>
#include <QButtonGroup>
#include <QCheckBox>
#include <QComboBox>
#include <QCursor>
#include <QDialog>
#include <QDebug>
#include <QDoubleSpinBox>
#include <QElapsedTimer>
#include <QFormLayout>
#include <QFrame>
#include <QKeyEvent>
#include <QGridLayout>
#include <QImage>
#include <QHBoxLayout>
#include <QInputDialog>
#include <QLabel>
#include <QLineEdit>
#include <QLinearGradient>
#include <QListWidget>
#include <QMessageBox>
#include <QMouseEvent>
#include <QPainter>
#include <QPixmap>
#include <QPixmapCache>
#include <QPointer>
#include <QProxyStyle>
#include <QPushButton>
#include <QRadioButton>
#include <QScreen>
#include <QRegularExpressionValidator>
#include <QScrollArea>
#include <QScrollBar>
#include <QSignalBlocker>
#include <QSlider>
#include <QSocketNotifier>
#include <QSpinBox>
#include <QStackedWidget>
#include <QStyle>
#include <QStyleOptionButton>
#include <QStyleOptionSlider>
#include <QStyleOptionSpinBox>
#include <QStyledItemDelegate>
#include <QTimer>
#include <QToolButton>
#include <QToolTip>
#include <QVBoxLayout>
#include <QWindow>

#include <dlfcn.h>
#include <fcntl.h>
#include <malloc.h>
#include <unistd.h>

#include <algorithm>
#include <array>
#include <cerrno>
#include <csignal>
#include <climits>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <functional>
#include <initializer_list>
#include <map>
#include <string>
#include <string_view>
#include <tuple>
#include <utility>
#include <memory>
#include <vector>

// QEvent's friend, as QtTest and QtWebEngine use it, so a test hook's wheel counts as the user's. Qt gives the focus on a wheel only for those.
QT_BEGIN_NAMESPACE
class QSpontaneKeyEvent {
public:
	static void setSpontaneous(QEvent *e) { e->setSpontaneous(); }
};
QT_END_NAMESPACE

namespace tukzmon {
namespace {

QString qs(const rust::String &s) { return QString::fromUtf8(s.data(), int(s.size())); }

// The style's own selection is a solid block meant for highlighted text, and in
// a dark theme that's white on bright blue. A tint of it under the plain text
// color reads in a light theme and a dark one.
void softenSelection(QWidget *w) {
	QPalette pal = w->palette();
	for (auto group : {QPalette::Active, QPalette::Inactive}) {
		const QColor base = pal.color(group, QPalette::Base);
		const QColor pick = pal.color(group, QPalette::Highlight);
		auto mix = [](float a, float b) { return a + ((b - a) * 0.35F); };
		const QColor tint = QColor::fromRgbF(mix(base.redF(), pick.redF()), mix(base.greenF(), pick.greenF()),
			mix(base.blueF(), pick.blueF()));
		pal.setColor(group, QPalette::Highlight, tint);
		pal.setColor(group, QPalette::HighlightedText, pal.color(group, QPalette::Text));
	}
	w->setPalette(pal);
}

// The scrolling pages and the tab list are a shade darker than the rest, so a
// page stands apart from what stays put. Both shades are within 1/16 of the way
// from the window color to the text color, so a dark theme keeps its own window
// color for the inset parts.
QColor shadeOf(const QColor &back, const QColor &ink, bool inset) {
	const float step = 1.0F / 16;
	const float darker = ink.lightnessF() > back.lightnessF() ? 0.0F : step;
	const float lighter = step - darker;
	const float f = inset ? darker : darker + ((lighter - darker) * 3 / 4);
	auto mix = [f](float a, float b) { return a + ((b - a) * f); };
	return QColor::fromRgbF(mix(back.redF(), ink.redF()), mix(back.greenF(), ink.greenF()),
		mix(back.blueF(), ink.blueF()));
}

// From the app's palette, so a widget shaded before it has a parent gets the
// same as one shaded after.
void shade(QWidget *w, bool inset) {
	const QPalette theme = QApplication::palette();
	QPalette pal = w->palette();
	for (auto group : {QPalette::Active, QPalette::Inactive, QPalette::Disabled}) {
		const QColor c = shadeOf(theme.color(group, QPalette::Window), theme.color(group, QPalette::WindowText), inset);
		pal.setColor(group, QPalette::Window, c);
		// a list draws on Base
		if (inset && qobject_cast<QAbstractItemView *>(w))
			pal.setColor(group, QPalette::Base, c);
	}
	w->setPalette(pal);
}

QString wrapped(const QString &tip) {
	const QByteArray u = tip.toUtf8();
	return qs(wrap_tip(rust::Str(u.constData(), size_t(u.size()))));
}

// A click that puts the focus in a field selects all of it, as Tab does, so
// what's typed next replaces it. That's on the release, and not after a drag,
// which keeps what it went over. A click in a field that has the focus
// already places the caret, as usual.
class SelectOnClick final : public QObject {
public:
	// `field` is a line edit, or a number box with one inside
	static void on(QWidget *field) {
		auto *edit = qobject_cast<QLineEdit *>(field);
		if (!edit)
			edit = field->findChild<QLineEdit *>();
		if (!edit)
			return;
		auto *watch = new SelectOnClick(field, edit);
		field->installEventFilter(watch);
		if (edit != field)
			edit->installEventFilter(watch);
	}

protected:
	bool eventFilter(QObject *o, QEvent *e) override {
		switch (e->type()) {
		case QEvent::FocusIn:
			if (o == field && static_cast<QFocusEvent *>(e)->reason() == Qt::MouseFocusReason) {
				// the press that focused it is delivered right after this, and may be on a spin arrow or the clear button rather than the text, which the edit never sees
				armed = true;
				hit = false;
				QTimer::singleShot(0, this, [this] { armed = armed && hit; });
			}
			break;
		case QEvent::FocusOut:
			if (o == field)
				armed = false;
			break;
		case QEvent::MouseButtonPress:
			if (o == edit)
				hit = true;
			else if (o == field)
				armed = false;
			break;
		case QEvent::MouseButtonRelease:
			// after the line edit has had the release, and a drag has
			// selected what it went over
			if (o == edit && static_cast<QMouseEvent *>(e)->button() == Qt::LeftButton && std::exchange(armed, false))
				QTimer::singleShot(0, field, [f = field, l = edit] {
					if (l->hasSelectedText())
						return;
					if (auto *spin = qobject_cast<QAbstractSpinBox *>(f))
						spin->selectAll();
					else
						l->selectAll();
				});
			break;
		default: break;
		}
		return false;
	}

private:
	SelectOnClick(QWidget *field, QLineEdit *edit) : QObject(field), field(field), edit(edit) {}
	QWidget *field;
	QLineEdit *edit;
	bool armed = false;
	bool hit = false;
};

// The wheel over a slider, number box or dropdown scrolls the page it's on,
// focused or not, and never changes the value. One on a page that doesn't
// scroll does nothing.
class WheelToPage final : public QObject {
public:
	using QObject::QObject;
	void guard(QWidget *w) {
		// or the wheel would put the focus there first
		w->setFocusPolicy(Qt::StrongFocus);
		w->installEventFilter(this);
		guarded.emplace_back(w);
		// what's under the pointer in a number box
		if (auto *edit = qobject_cast<QAbstractSpinBox *>(w) ? w->findChild<QLineEdit *>() : nullptr)
			edit->installEventFilter(this);
	}

protected:
	bool eventFilter(QObject *o, QEvent *e) override {
		if (e->type() != QEvent::Wheel || !o->isWidgetType())
			return false;
		for (QWidget *p = static_cast<QWidget *>(o)->parentWidget(); p; p = p->parentWidget())
			if (auto *s = qobject_cast<QAbstractScrollArea *>(p)) {
				QApplication::sendEvent(s->viewport(), e);
				break;
			}
		return true;
	}

public:
	std::vector<QPointer<QWidget>> guarded;
};

// Qt shows a plain text tip as one line however long, so every tip in the
// window goes through here first.
class TipWrap final : public QObject {
protected:
	bool eventFilter(QObject *o, QEvent *e) override {
		if (e->type() != QEvent::ToolTip || !o->isWidgetType())
			return false;
		auto *w = static_cast<QWidget *>(o);
		// none of its own, so the widget passes it on to its parent
		if (w->toolTip().isEmpty())
			return false;
		QToolTip::showText(static_cast<QHelpEvent *>(e)->globalPos(), wrapped(w->toolTip()), w, QRect(),
			w->toolTipDuration());
		return true;
	}
};

// Room from a button's text to the inner edge of its frame, at the least.
// Fusion leaves 3 px over and under, and as little across on a long label.
// One floor for every button, so a row of them is one height.
constexpr int BUTTON_PAD_ACROSS = 12;
constexpr int BUTTON_PAD_DOWN = 8;

// Some dark themes draw an empty checkbox with an edge close to the window
// color, so it all but vanishes. An edge in the text color, a little faded,
// shows in a light theme and a dark one. Buttons also get more room around
// their text than most styles give, and a slider's handle is as tall as the
// slider.
class BoxStyle final : public QProxyStyle {
public:
	// Fusion fills a slider's groove in the palette's Highlight, and the GTK
	// theme's disabled Highlight is the same accent, so a grayed slider stayed
	// blue beside its grayed label.
	void drawComplexControl(ComplexControl cc, const QStyleOptionComplex *opt, QPainter *p,
		const QWidget *w) const override {
		const auto *s = qstyleoption_cast<const QStyleOptionSlider *>(opt);
		if (cc != CC_Slider || !s || (s->state & State_Enabled)) {
			QProxyStyle::drawComplexControl(cc, opt, p, w);
			return;
		}
		QStyleOptionSlider grey(*s);
		grey.palette.setColor(QPalette::Highlight, grey.palette.color(QPalette::Disabled, QPalette::WindowText));
		QProxyStyle::drawComplexControl(cc, &grey, p, w);
	}
	QRect subControlRect(ComplexControl cc, const QStyleOptionComplex *opt, SubControl sc,
		const QWidget *w) const override {
		QRect r = QProxyStyle::subControlRect(cc, opt, sc, w);
		const auto *s = qstyleoption_cast<const QStyleOptionSlider *>(opt);
		if (cc != CC_Slider || sc != SC_SliderHandle || !s || s->orientation != Qt::Horizontal ||
			s->tickPosition != QSlider::NoTicks)
			return r;
		r.setTop(s->rect.top());
		r.setBottom(s->rect.bottom());
		return r;
	}
	QSize sizeFromContents(ContentsType ct, const QStyleOption *opt, const QSize &csz,
		const QWidget *w) const override {
		QSize s = QProxyStyle::sizeFromContents(ct, opt, csz, w);
		const auto *b = qstyleoption_cast<const QStyleOptionButton *>(opt);
		if (ct != CT_PushButton || !b || b->text.isEmpty())
			return s;
		// the frame's inset, as SE_PushButtonContents takes it
		int inset = pixelMetric(PM_DefaultFrameWidth, opt, w);
		if (b->features & QStyleOptionButton::AutoDefaultButton)
			inset += pixelMetric(PM_ButtonDefaultIndicator, opt, w);
		return s.expandedTo(csz + QSize(2 * (inset + BUTTON_PAD_ACROSS), 2 * (inset + BUTTON_PAD_DOWN)));
	}
	void drawPrimitive(PrimitiveElement pe, const QStyleOption *opt, QPainter *p, const QWidget *w) const override {
		QProxyStyle::drawPrimitive(pe, opt, p, w);
		if (pe != PE_IndicatorCheckBox && pe != PE_IndicatorRadioButton)
			return;
		QColor edge = opt->palette.color(QPalette::WindowText);
		edge.setAlphaF(0.6F);
		p->save();
		p->setRenderHint(QPainter::Antialiasing);
		p->setPen(QPen(edge, 1));
		p->setBrush(Qt::NoBrush);
		const QRectF r = QRectF(opt->rect).adjusted(0.5, 0.5, -0.5, -0.5);
		if (pe == PE_IndicatorRadioButton)
			p->drawEllipse(r);
		else
			p->drawRoundedRect(r, 2, 2);
		p->restore();
	}
};

// A press on the track puts the handle under the pointer and goes on as a drag,
// where Qt's own slider pages toward it. A press on the handle drags it from
// where it was taken, so a grab never nudges it onto the next detent.
class TrackSlider final : public QSlider {
public:
	TrackSlider() : QSlider(Qt::Horizontal) {}
	QRect part(QStyle::SubControl sc) const {
		QStyleOptionSlider opt;
		initStyleOption(&opt);
		return style()->subControlRect(QStyle::CC_Slider, &opt, sc, this);
	}

protected:
	void mousePressEvent(QMouseEvent *e) override {
		QRect handle = part(QStyle::SC_SliderHandle);
		if (e->buttons() != Qt::LeftButton || handle.contains(e->position().toPoint())) {
			QSlider::mousePressEvent(e);
			return;
		}
		QStyleOptionSlider opt;
		initStyleOption(&opt);
		const QRect groove = part(QStyle::SC_SliderGroove);
		const int x = e->position().toPoint().x() - groove.x() - (handle.width() / 2);
		setSliderPosition(
			QStyle::sliderValueFromPosition(minimum(), maximum(), x, groove.width() - handle.width(), opt.upsideDown));
		// a detent can pull it off the pointer, so grab it where it went
		handle = part(QStyle::SC_SliderHandle);
		const QPointF at = handle.center();
		QMouseEvent grab(e->type(), at, mapToGlobal(at), e->button(), e->buttons(), e->modifiers(),
			e->pointingDevice());
		QSlider::mousePressEvent(&grab);
		e->setAccepted(grab.isAccepted());
	}
};

constexpr int SLIDER_STEPS = 1000;
constexpr int HEAD_GAP = 22;

// QScrollArea's own hint stops at about 24 lines, so a tall tab opened with a
// scroll bar it had no need for. Every graph's colors on one page is far
// taller than the rest, so that page asks for no height and scrolls in what
// the other tabs set.
class FitScroll final : public QScrollArea {
public:
	bool ownHeight = true;
	QSize sizeHint() const override {
		QSize s = QScrollArea::sizeHint();
		// its width stops short too, which squeezed the graph list's dropdowns
		if (widget())
			s.setWidth(std::max(s.width(),
				widget()->sizeHint().width() + (2 * frameWidth()) +
					(ownHeight ? 0 : verticalScrollBar()->sizeHint().width())));
		if (!ownHeight)
			s.setHeight(minimumSizeHint().height());
		else if (widget())
			s.setHeight(std::max(s.height(), widget()->sizeHint().height() + (2 * frameWidth())));
		return s;
	}
};

// The room is the screen less its panels, and the frame is the window
// manager's, which isn't known until the window is up.
QSize fitSize(QSize want, const QRect &room, const QMargins &frame) {
	return want.boundedTo(room.size().shrunkBy(frame));
}

// A press or drag on the square or the strip, or an arrow key on it.
class PickArea : public QWidget {
public:
	std::function<void(double, double)> moved;
	double h = 0, s = 0, v = 0;

protected:
	// x and y are 0 to 1 across the area, clamped, so a drag off the edge keeps it there
	virtual void pickAt(double x, double y) = 0;
	virtual void arrow(int dx, int dy, double by) = 0;

	void mousePressEvent(QMouseEvent *e) override {
		if (e->button() == Qt::LeftButton)
			pickFrom(e);
	}
	void mouseMoveEvent(QMouseEvent *e) override {
		if (e->buttons() & Qt::LeftButton)
			pickFrom(e);
	}
	void keyPressEvent(QKeyEvent *e) override {
		const double by = e->modifiers() & Qt::ShiftModifier ? 0.1 : 0.01;
		switch (e->key()) {
		case Qt::Key_Left: arrow(-1, 0, by); break;
		case Qt::Key_Right: arrow(1, 0, by); break;
		case Qt::Key_Up: arrow(0, -1, by); break;
		case Qt::Key_Down: arrow(0, 1, by); break;
		default: QWidget::keyPressEvent(e);
		}
	}
	void edge(QPainter &p) {
		const bool on = hasFocus();
		p.setPen(QPen(palette().color(on ? QPalette::Highlight : QPalette::Mid), on ? 2 : 1));
		p.setBrush(Qt::NoBrush);
		p.drawRect(QRectF(rect()).adjusted(0.5, 0.5, -0.5, -0.5));
	}

private:
	void pickFrom(QMouseEvent *e) {
		const QPointF at = e->position();
		pickAt(std::clamp(at.x() / std::max(1, width() - 1), 0.0, 1.0),
			std::clamp(at.y() / std::max(1, height() - 1), 0.0, 1.0));
	}
};

// saturation left to right, brightness bottom to top, at one hue
class SvSquare final : public PickArea {
public:
	explicit SvSquare(int side) {
		setFixedSize(side, side);
		setFocusPolicy(Qt::StrongFocus);
		setCursor(Qt::CrossCursor);
	}

protected:
	void pickAt(double x, double y) override { moved(x, 1 - y); }
	void arrow(int dx, int dy, double by) override {
		moved(std::clamp(s + (dx * by), 0.0, 1.0), std::clamp(v - (dy * by), 0.0, 1.0));
	}
	void paintEvent(QPaintEvent *) override {
		QPainter p(this);
		p.fillRect(rect(), QColor::fromHsvF(float(h), 1, 1));
		QLinearGradient white(0, 0, width(), 0);
		white.setColorAt(0, QColor(255, 255, 255));
		white.setColorAt(1, QColor(255, 255, 255, 0));
		p.fillRect(rect(), white);
		QLinearGradient black(0, 0, 0, height());
		black.setColorAt(0, QColor(0, 0, 0, 0));
		black.setColorAt(1, QColor(0, 0, 0));
		p.fillRect(rect(), black);
		edge(p);
		const QColor now = QColor::fromHsvF(float(h), float(s), float(v));
		const bool light = 0.2126 * now.redF() + 0.7152 * now.greenF() + 0.0722 * now.blueF() > 0.5;
		p.setRenderHint(QPainter::Antialiasing);
		p.setPen(QPen(light ? Qt::black : Qt::white, 2));
		p.drawEllipse(QPointF(s * (width() - 1), (1 - v) * (height() - 1)), 5, 5);
	}
};

// the hue, top to bottom
class HueStrip final : public PickArea {
public:
	HueStrip(int w, int h) {
		setFixedSize(w, h);
		setFocusPolicy(Qt::StrongFocus);
	}

protected:
	void pickAt(double, double y) override { moved(y, 0); }
	void arrow(int dx, int dy, double by) override {
		if (dy)
			moved(std::fmod(h + (dy * by) + 1, 1), 0);
		else
			focusNextPrevChild(dx > 0);
	}
	void paintEvent(QPaintEvent *) override {
		QPainter p(this);
		QLinearGradient ramp(0, 0, 0, height());
		for (int k = 0; k <= 6; k++)
			ramp.setColorAt(k / 6.0, QColor::fromHsvF(k == 6 ? 0 : float(k) / 6.0F, 1, 1));
		p.fillRect(rect(), ramp);
		edge(p);
		// the strip is every hue, so its marker is black and white
		const double y = h * (height() - 1);
		p.fillRect(QRectF(0, y - 2.5, width(), 5), Qt::black);
		p.fillRect(QRectF(1, y - 1.5, width() - 2, 3), Qt::white);
	}
};

// For a dialog's destructor. Its members go before Qt deletes the children,
// whose handlers use them, and a shown child that loses the focus or the
// pointer then fires one. So none of those handlers run once the members
// start going.
void quiet(QDialog *w) {
	for (QObject *o : w->findChildren<QObject *>())
		QObject::disconnect(o, nullptr, w, nullptr);
	w->hide();
}

// SilkTerm's picker rather than the toolkit's. The row behind follows every change,
// and Cancel puts back all of it.
class ColorPicker final : public QDialog {
public:
	ColorPicker(Dialog &d, const QString &title, std::function<void()> changed, QWidget *parent)
		: QDialog(parent), d(d), changed(std::move(changed)) {
		setWindowTitle(title);
		const int line = fontMetrics().height();
		square = new SvSquare(line * 12);
		strip = new HueStrip(line * 3 / 2, line * 12);
		square->moved = [this](double s, double v) { set(state.h, s, v); };
		strip->moved = [this](double h, double) { set(h, state.s, state.v); };
		square->setToolTip("Pick how strong the color is, left to right, and how bright, bottom to top. The "
						   "arrow keys move the marker, and holding Shift moves it further.");
		strip->setToolTip("Pick the color's hue, top to bottom. Up and Down move the marker, and holding "
						  "Shift moves it further.");

		state = pick_state(d);
		auto *form = new QFormLayout;
		for (size_t i = 0; i < state.labels.size(); i++) {
			const bool hex = i >= state.percents.size();
			QWidget *box = nullptr;
			if (hex) {
				auto *edit = new QLineEdit;
				edit->setValidator(new QRegularExpressionValidator(QRegularExpression("#?[0-9a-fA-F]{0,6}"), edit));
				edit->setMaximumWidth(edit->fontMetrics().horizontalAdvance("#DDDDDDD") + 16);
				connect(edit, &QLineEdit::textEdited, this, [this, i, edit](const QString &t) {
					if (pick_type(this->d, i, t.toStdString()))
						sync(edit);
				});
				// a half-typed hex shows the color again on the way out
				connect(edit, &QLineEdit::editingFinished, this, [this] { sync(nullptr); });
				hexBox = edit;
				box = edit;
				SelectOnClick::on(edit);
			} else {
				auto *spin = new QSpinBox;
				spin->setRange(0, 100);
				connect(spin, &QSpinBox::valueChanged, this, [this, i, spin](int v) {
					if (pick_type(this->d, i, std::to_string(v)))
						sync(spin);
				});
				spins.push_back(spin);
				box = spin;
				SelectOnClick::on(spin);
			}
			box->setToolTip(qs(state.tips[i]));
			form->addRow(qs(state.labels[i]), box);
		}

		auto *cancel = new QPushButton("&Cancel");
		auto *ok = new QPushButton("&OK");
		// Cancel stays auto default, so Enter on it cancels
		ok->setDefault(true);
		cancel->setToolTip("Put the color back as it was, and close.");
		ok->setToolTip("Keep this color, and close.");
		connect(cancel, &QPushButton::clicked, this, &QDialog::reject);
		connect(ok, &QPushButton::clicked, this, &QDialog::accept);
		auto *buttons = new QHBoxLayout;
		buttons->addStretch(1);
		buttons->addWidget(cancel);
		buttons->addWidget(ok);

		auto *top = new QHBoxLayout;
		top->addWidget(square, 0, Qt::AlignTop);
		top->addWidget(strip, 0, Qt::AlignTop);
		top->addSpacing(line);
		top->addLayout(form);
		auto *outer = new QVBoxLayout(this);
		outer->addLayout(top);
		outer->addLayout(buttons);
		sync(nullptr);
		square->setFocus();
	}

	ColorPicker(const ColorPicker &) = delete;
	ColorPicker &operator=(const ColorPicker &) = delete;
	ColorPicker(ColorPicker &&) = delete;
	ColorPicker &operator=(ColorPicker &&) = delete;
	~ColorPicker() override { quiet(this); }

	void done(int r) override {
		pick_close(d, r == QDialog::Accepted);
		changed();
		QDialog::done(r);
	}

private:
	Dialog &d;
	std::function<void()> changed;
	PickState state;
	SvSquare *square = nullptr;
	HueStrip *strip = nullptr;
	std::vector<QSpinBox *> spins;
	QLineEdit *hexBox = nullptr;

	void set(double h, double s, double v) {
		pick_set(d, h, s, v);
		sync(nullptr);
	}

	// `typing` is the box being typed in, which keeps its own text
	void sync(QWidget *typing) {
		state = pick_state(d);
		for (PickArea *a : {static_cast<PickArea *>(square), static_cast<PickArea *>(strip)}) {
			a->h = state.h;
			a->s = state.s;
			a->v = state.v;
			a->update();
		}
		for (size_t i = 0; i < spins.size(); i++) {
			if (spins[i] == typing)
				continue;
			const QSignalBlocker b(spins[i]);
			spins[i]->setValue(state.percents[i]);
		}
		if (hexBox != typing) {
			const QSignalBlocker b(hexBox);
			hexBox->setText(qs(state.hex));
		}
		changed();
	}
};

// The handle at the right end of a graph list row. Dragging it moves the row,
// and so do Up and Down while it has focus.
class Gripper final : public QWidget {
public:
	std::function<void(QPoint)> dragged;
	std::function<void(int)> stepped;

	Gripper() {
		setFocusPolicy(Qt::StrongFocus);
		setCursor(Qt::OpenHandCursor);
		const int line = fontMetrics().height();
		setFixedSize(line, line * 3 / 2);
	}

protected:
	void mousePressEvent(QMouseEvent *e) override {
		if (e->button() != Qt::LeftButton)
			return;
		setCursor(Qt::ClosedHandCursor);
		setFocus(Qt::MouseFocusReason);
	}
	void mouseMoveEvent(QMouseEvent *e) override {
		if (e->buttons() & Qt::LeftButton)
			dragged(e->globalPosition().toPoint());
	}
	void mouseReleaseEvent(QMouseEvent *) override { setCursor(Qt::OpenHandCursor); }
	void keyPressEvent(QKeyEvent *e) override {
		switch (e->key()) {
		case Qt::Key_Up: stepped(-1); break;
		case Qt::Key_Down: stepped(1); break;
		default: QWidget::keyPressEvent(e);
		}
	}
	void focusInEvent(QFocusEvent *) override { update(); }
	void focusOutEvent(QFocusEvent *) override { update(); }
	// 2 columns of 3 dots, the usual drag handle
	void paintEvent(QPaintEvent *) override {
		QPainter p(this);
		p.setRenderHint(QPainter::Antialiasing);
		p.setPen(Qt::NoPen);
		// Mid all but vanishes in some light styles
		QColor ink = palette().color(QPalette::WindowText);
		ink.setAlphaF(0.45F);
		p.setBrush(hasFocus() ? palette().color(QPalette::Highlight) : ink);
		const double dot = std::max(2.0, width() / 6.0);
		const QPointF mid(width() / 2.0, height() / 2.0);
		for (const int col : {-1, 1})
			for (const int row : {-1, 0, 1})
				p.drawEllipse(mid + QPointF(col * dot, row * dot * 2), dot / 2, dot / 2);
	}
};

// A graph list row's graph, read and drawn here with the window's look, so a
// change shows before Apply.
class LiveGraph final : public QWidget {
public:
	LiveGraph(Live &live, std::string name) : live(live), name(std::move(name)) {
		setFixedSize(0, fontMetrics().height() * 3 / 2);
		setMouseTracking(true);
	}

	// The graph's own width, as in the panel. A very wide one is squeezed to
	// fit the window, so its whole time span still shows.
	void fit() {
		own = int(live_width(live, name));
		const int most = 512;
		setFixedWidth(std::min(own, most));
		update();
	}

	// after a tick, so an open tip stays current, as in the panel. A graph the
	// tick didn't read would draw the same, so it isn't redrawn.
	void tick(bool read) {
		if (read)
			update();
		if (underMouse() && QToolTip::isVisible())
			showTip(QCursor::pos());
	}

protected:
	void paintEvent(QPaintEvent *) override {
		const auto [w, h, scale] = drawn();
		if (w <= 0 || h <= 0)
			return;
		auto px = live_draw(live, name, size_t(w), size_t(h), size_t(scale));
		if (px.size() != size_t(w) * size_t(h))
			return;
		// cairo's ARGB32 is Qt's premultiplied one
		const QImage img(reinterpret_cast<const uchar *>(px.data()), w, h, qsizetype(w) * 4,
			QImage::Format_ARGB32_Premultiplied);
		QPainter p(this);
		p.drawImage(rect(), img);
		if (!framePending && live_moving(live, name)) {
			framePending = true;
			const double hz = screen() != nullptr && screen()->refreshRate() > 0 ? screen()->refreshRate() : 60.0;
			const auto ms = std::max(1L, std::lround(1000.0 * double(frames_apart(hz)) / hz));
			QTimer::singleShot(int(ms), Qt::PreciseTimer, this, [this] {
				framePending = false;
				update();
			});
		}
	}
	void mouseMoveEvent(QMouseEvent *e) override {
		point(e->position().x());
		if (QToolTip::isVisible())
			showTip(e->globalPosition().toPoint());
	}
	void leaveEvent(QEvent *) override {
		if (live_leave(live))
			update();
	}
	bool event(QEvent *e) override {
		if (e->type() != QEvent::ToolTip)
			return QWidget::event(e);
		auto *help = static_cast<QHelpEvent *>(e);
		point(help->pos().x());
		showTip(help->globalPos());
		return true;
	}

private:
	// device pixels, as drawn before a squeeze to fit the window
	std::tuple<int, int, int> drawn() const {
		const double dpr = devicePixelRatioF();
		return {int(std::lround(own * dpr)), int(std::lround(height() * dpr)), int(std::max(1L, std::lround(dpr)))};
	}
	// the hover line goes where the pointer is in the drawn graph, squeezed or not
	void point(double x) {
		const int w = std::get<0>(drawn());
		if (w <= 0 || width() <= 0)
			return;
		const auto col = size_t(std::max(0.0, std::floor(x * w / width())));
		if (live_hover(live, name, col, size_t(w)))
			update();
	}
	void showTip(QPoint at) {
		const auto [w, h, scale] = drawn();
		QToolTip::showText(at, qs(wrap_tip(live_tip(live, name, size_t(w), size_t(h), size_t(scale)))), this);
	}

	Live &live;
	std::string name;
	int own = 0;
	bool framePending = false;
};

// counts the style changes on what it watches
class StyleCount final : public QObject {
public:
	int n = 0;

protected:
	bool eventFilter(QObject *o, QEvent *e) override {
		n += int(e->type() == QEvent::StyleChange);
		return QObject::eventFilter(o, e);
	}
};

// Qt sends a change event for a tip set to what it was, and lays the grid
// out again for a height set to what it was, and a refresh sets most to
// what they were.
// Plain text, since a theme name or a path can have a tag in it, which Qt's auto format would draw rather than show as typed.
QMessageBox::StandardButton showBox(QWidget *parent, QMessageBox::Icon icon, const QString &title, const QString &text, QMessageBox::StandardButtons buttons = QMessageBox::Ok, QMessageBox::StandardButton byDefault = QMessageBox::NoButton) {
	QMessageBox box(icon, title, text, buttons, parent);
	box.setTextFormat(Qt::PlainText);
	if (byDefault != QMessageBox::NoButton)
		box.setDefaultButton(byDefault);
	return QMessageBox::StandardButton(box.exec());
}

void setTip(QWidget *w, const QString &tip) {
	if (w->toolTip() != tip)
		w->setToolTip(tip);
}

void setMinHeight(QGridLayout *grid, int row, int height) {
	if (grid->rowMinimumHeight(row) != height)
		grid->setRowMinimumHeight(row, height);
}

// counts the events of one type that reach what it watches, and names what
// got them
class EventCount final : public QObject {
public:
	explicit EventCount(QEvent::Type type) : type(type) {}
	QEvent::Type type;
	int n = 0;
	QStringList got;

	void reset() {
		n = 0;
		got.clear();
	}

protected:
	bool eventFilter(QObject *o, QEvent *e) override {
		if (e->type() == type) {
			n++;
			const QString name = o->metaObject()->className();
			got.push_back(o->objectName().isEmpty() ? name : name + " " + o->objectName());
		}
		return QObject::eventFilter(o, e);
	}
};

// Qt's minimum for a dropdown is wider than a short one is drawn, so a
// layout left a gap between it and its revert.
class SnugCombo final : public QComboBox {
public:
	QSize minimumSizeHint() const override { return QComboBox::minimumSizeHint().boundedTo(sizeHint()); }
};

// bold and a bit bigger, whether the font is sized in points or pixels
QFont marked(QFont f) {
	f.setBold(true);
	if (f.pointSizeF() > 0)
		f.setPointSizeF(f.pointSizeF() * 1.15);
	else
		f.setPixelSize(int(std::lround(f.pixelSize() * 1.15)));
	return f;
}

// A search result: its path with a small triangle between the parts, and the
// matched letters bold, a bit bigger and in the selection color.
class HitDelegate final : public QStyledItemDelegate {
public:
	using QStyledItemDelegate::QStyledItemDelegate;
	static constexpr int PARTS = Qt::UserRole;
	static constexpr int MARKED = Qt::UserRole + 1;
	static constexpr int MARKS = Qt::UserRole + 2;

	void paint(QPainter *p, const QStyleOptionViewItem &opt, const QModelIndex &at) const override {
		QStyleOptionViewItem o(opt);
		initStyleOption(&o, at);
		o.text.clear();
		const QWidget *w = o.widget;
		(w ? w->style() : QApplication::style())->drawControl(QStyle::CE_ItemViewItem, &o, p, w);
		p->save();
		p->setRenderHint(QPainter::Antialiasing);
		const QFontMetrics fm(o.font);
		const QFont big = marked(o.font);
		const QColor ink =
			o.palette.color(o.state & QStyle::State_Selected ? QPalette::HighlightedText : QPalette::Text);
		QColor dim = ink;
		dim.setAlphaF(0.55F);
		const int base = o.rect.top() + ((o.rect.height() + fm.ascent() - fm.descent()) / 2);
		int x = o.rect.left() + fm.averageCharWidth();
		for (const Run &r : runsOf(at)) {
			if (r.sep) {
				const int gap = fm.averageCharWidth();
				const double half = fm.height() / 4.0;
				const double mid = o.rect.center().y() + 0.5;
				const std::array<QPointF, 3> tri{QPointF(x + gap, mid - half), QPointF(x + gap + half, mid),
					QPointF(x + gap, mid + half)};
				p->setPen(Qt::NoPen);
				p->setBrush(dim);
				p->drawPolygon(tri.data(), int(tri.size()));
				x += sepWidth(fm);
				continue;
			}
			p->setFont(r.mark ? big : o.font);
			p->setPen(r.mark ? QApplication::palette().color(QPalette::Highlight) : ink);
			p->drawText(x, base, r.text);
			x += QFontMetrics(p->font()).horizontalAdvance(r.text);
		}
		p->restore();
	}

	QSize sizeHint(const QStyleOptionViewItem &opt, const QModelIndex &at) const override {
		const QFontMetrics fm(opt.font);
		const QFontMetrics bm(marked(opt.font));
		int w = 2 * fm.averageCharWidth();
		for (const Run &r : runsOf(at))
			w += r.sep ? sepWidth(fm) : (r.mark ? bm : fm).horizontalAdvance(r.text);
		return {w, bm.height() * 3 / 2};
	}

private:
	struct Run {
		QString text;
		bool mark = false;
		bool sep = false;
	};

	static int sepWidth(const QFontMetrics &fm) { return (2 * fm.averageCharWidth()) + (fm.height() / 4); }

	static std::vector<Run> runsOf(const QModelIndex &at) {
		const QStringList parts = at.data(PARTS).toStringList();
		const int marked = at.data(MARKED).toInt();
		const auto marks = at.data(MARKS).value<QList<int>>();
		std::vector<Run> out;
		for (int i = 0; i < parts.size(); i++) {
			if (i > 0)
				out.push_back({.text = {}, .mark = false, .sep = true});
			const QString &t = parts[i];
			int from = 0;
			for (int k = 0; i == marked && k + 1 < marks.size(); k += 2) {
				const int a = std::clamp(marks[k], from, int(t.size()));
				const int b = std::clamp(marks[k + 1], a, int(t.size()));
				if (a > from)
					out.push_back({.text = t.mid(from, a - from)});
				if (b > a)
					out.push_back({.text = t.mid(a, b - a), .mark = true});
				from = b;
			}
			if (from < t.size())
				out.push_back({.text = t.mid(from)});
		}
		return out;
	}
};

// How long a row that search went to stays lit, and how much of that before
// it fades.
constexpr int FLASH_MS = 1500;
constexpr int FLASH_HOLD_MS = 500;

// The tint over that row, which the mouse goes through.
class Flash final : public QWidget {
public:
	Flash(QWidget *on, const QRect &at) : QWidget(on) {
		setAttribute(Qt::WA_TransparentForMouseEvents);
		setFocusPolicy(Qt::NoFocus);
		setGeometry(at.adjusted(-4, -2, 4, 2));
		raise();
		show();
		clock.start();
		auto *tick = new QTimer(this);
		connect(tick, &QTimer::timeout, this, [this] {
			if (clock.elapsed() >= FLASH_MS)
				deleteLater();
			else
				update();
		});
		tick->start(30);
	}

protected:
	void paintEvent(QPaintEvent *) override {
		const auto t = double(clock.elapsed());
		const double fade = std::clamp(1 - ((t - FLASH_HOLD_MS) / (FLASH_MS - FLASH_HOLD_MS)), 0.0, 1.0);
		QColor c = QApplication::palette().color(QPalette::Highlight);
		c.setAlphaF(float(0.38 * fade));
		QPainter(this).fillRect(rect(), c);
	}

private:
	QElapsedTimer clock;
};

struct Row {
	RowInfo info;
	QLabel *label = nullptr;
	QCheckBox *check = nullptr;
	TrackSlider *slider = nullptr;
	QDoubleSpinBox *spin = nullptr;
	QComboBox *combo = nullptr;
	QLineEdit *line = nullptr;
	QPushButton *chip = nullptr;
	QToolButton *revert = nullptr;
	QWidget *control = nullptr;
	QLabel *head = nullptr;
	QFrame *rule = nullptr;
	QGridLayout *grid = nullptr;
	// the line its control and revert sit in, for a same_line row to join too
	QHBoxLayout *joined = nullptr;
	// in the label column, from line_label, while label sits by its box
	QLabel *lineLabel = nullptr;
	// the line's label, for a screen reader, on every row of the line
	QString lineName;
	int gap = -1;
	// in a section's column, where lineUpSections sets the gap
	bool sided = false;
	// as the last refresh read it, for the graph list's revert
	bool canReset = false;
	std::vector<QRadioButton *> radios;
	// what a dropdown's items stand for, which can change as themes are saved
	std::vector<std::string> keys;
	// the color the chip was last styled with
	QString chipColor;
	std::string id() const { return std::string(info.id); }
};

class Window final : public QDialog {
public:
	explicit Window(Dialog &d)
		: d(d), live(live_new(d)), tabList(new QListWidget), pages(new QStackedWidget), search(new QLineEdit) {
		setWindowTitle(qs(dialog_title(d)));
		auto tabs = dialog_tabs(d);
		for (auto &r : dialog_rows(d)) {
			auto row = std::make_unique<Row>();
			row->info = r;
			rows.push_back(std::move(row));
		}

		tabList->setAccessibleName("Pages");
		search->setPlaceholderText("Search (Ctrl+F)");
		search->setAccessibleName("Search");
		search->setClearButtonEnabled(true);
		SelectOnClick::on(search);
		search->setToolTip("Find a setting by its name, or by another word for it. Up and Down pick a result, "
						   "and Enter goes to it.");
		shade(this, false);
		// before the selection, which is tinted from its Base
		shade(tabList, true);
		softenSelection(tabList);

		auto hasRows = [this](int tab) {
			return std::ranges::any_of(rows, [tab](auto &r) { return r->info.tab == tab; });
		};
		// knobs lists a parent before its tabs, so one pass finds every stack
		std::vector<QStackedWidget *> stackOf(tabs.size(), nullptr);
		for (size_t i = 0; i < tabs.size(); i++) {
			bool parent = false;
			for (auto &t : tabs)
				parent |= t.parent == int(i);
			int depth = 0;
			for (int p = tabs[i].parent; p >= 0; p = tabs[size_t(p)].parent)
				depth++;
			tabList->addItem(new QListWidgetItem(QString(qsizetype(depth) * 4, ' ') + qs(tabs[i].label)));
			linePaths.push_back(
				tabs[i].parent >= 0 ? linePaths[size_t(tabs[i].parent)] + "/" + qs(tabs[i].label) : qs(tabs[i].label));
			lineTab.push_back(int(i));
			lineUp.push_back(tabs[i].parent);
			leaf.push_back(!parent);
			// a tab with rows of its own keeps them on top of the tabs under it
			const int up = tabs[i].parent;
			if (up >= 0 && stackOf[size_t(up)]) {
				QStackedWidget *stack = stackOf[size_t(up)];
				tabPage.push_back(tabPage[size_t(up)]);
				subPage.push_back({stack, stack->addWidget(buildPage(int(i), tabs[i], true))});
				continue;
			}
			if (parent && !hasRows(int(i))) {
				tabPage.push_back(-1);
				subPage.push_back({});
				continue;
			}
			QWidget *page = buildPage(int(i), tabs[i], !parent);
			subPage.push_back({});
			if (parent) {
				stackOf[i] = new QStackedWidget;
				subPage.back() = {.stack = stackOf[i], .index = 0};
				// no rule under the parent's rows, since the shade change marks the edge
				auto *holder = new QWidget;
				auto *v = new QVBoxLayout(holder);
				v->setContentsMargins(0, 0, 0, 0);
				v->addWidget(page);
				v->addWidget(stackOf[i], 1);
				page = holder;
			}
			tabPage.push_back(pages->addWidget(page));
		}
		orderSections();
		const int tabWidth = tabList->sizeHintForColumn(0);
		tabList->setFixedWidth(tabWidth + (2 * tabList->frameWidth()) + 24);
		for (int i = 0; i < tabList->count(); i++)
			tabList->item(i)->setSizeHint(QSize(tabWidth, tabList->fontMetrics().height() * 2));
		// one width for every number box, so the sliders all end in one column
		int numberWidth = 0;
		for (auto &r : rows)
			if (r->spin)
				numberWidth = std::max(numberWidth, r->spin->sizeHint().width());
		for (auto &r : rows)
			if (r->spin)
				r->spin->setFixedWidth(numberWidth);
		// and one label width per side of the sections, so their colors line up
		for (size_t side = 0; side < 2; side++) {
			int labelWidth = 0;
			for (auto &r : rows)
				// a same_line row's label sits in the row it joins
				if (r->label && !r->info.section.empty() && !r->info.same_line && r->info.line_label.empty() &&
					size_t(r->info.beside) == side)
					labelWidth = std::max(labelWidth, r->label->sizeHint().width());
			for (auto &s : sections) {
				s.side[side]->setColumnMinimumWidth(0, labelWidth);
				if (side == 0 && s.lead)
					s.lead->setColumnMinimumWidth(0, labelWidth);
			}
		}
		connect(tabList, &QListWidget::currentRowChanged, this, [this](int i) {
			showTab(i);
			leaveSearch();
		});
		connect(tabList, &QListWidget::itemClicked, this, [this] { leaveSearch(); });
		area = new QStackedWidget;
		area->addWidget(pages);
		area->addWidget(buildResults());
		connect(search, &QLineEdit::textChanged, this, [this](const QString &t) { runSearch(t); });

		resetButton = new QPushButton("Reset history");
		resetButton->setAutoDefault(false);
		resetButton->setToolTip("Start every graph over now, in the panel too. With Keep across restarts on, the "
								"history saved across restarts is deleted too.");
		connect(resetButton, &QPushButton::clicked, this, [this] { resetHistory(); });

		// Cancel stands a little apart from the 2 that save
		auto *cancel = new QPushButton("&Cancel");
		applyButton = new QPushButton("&Apply");
		auto *closeButton = new QPushButton("&OK");
		cancel->setToolTip("Discard every change and close Settings.");
		applyButton->setToolTip("Save changes now, without closing Settings.");
		closeButton->setToolTip("Save changes and close Settings.");
		closeButton->setDefault(true);
		connect(cancel, &QPushButton::clicked, this, &QDialog::reject);
		connect(applyButton, &QPushButton::clicked, this, [this] { save(); });
		connect(closeButton, &QPushButton::clicked, this, [this] {
			if (save())
				accept();
		});
		int gap = style()->layoutSpacing(QSizePolicy::PushButton, QSizePolicy::PushButton, Qt::Horizontal);
		if (gap < 0)
			gap = 6;
		auto *buttons = new QHBoxLayout;
		buttons->setSpacing(0);
		// under the pages, where Keep across restarts is
		buttons->addSpacing(tabList->minimumWidth() + gap);
		buttons->addWidget(resetButton);
		buttons->addStretch(1);
		buttons->addWidget(cancel);
		buttons->addSpacing(2 * gap);
		buttons->addWidget(applyButton);
		buttons->addSpacing(gap);
		buttons->addWidget(closeButton);
		bottom = {resetButton, cancel, applyButton, closeButton};

		// the search box stays put over the page, which the results stand in for
		auto *right = new QVBoxLayout;
		right->addWidget(search);
		right->addWidget(area, 1);
		auto *body = new QHBoxLayout;
		body->addWidget(tabList);
		body->addLayout(right, 1);
		auto *outer = new QVBoxLayout(this);
		outer->addLayout(body, 1);
		outer->addSpacing(HEAD_GAP / 2);
		outer->addLayout(buttons);
		laidOut = true;
		orderTabs();

		tabList->setCurrentRow(0);
		refresh();
		goBack();
		qApp->installEventFilter(this);
		if (list) {
			auto *tick = new QTimer(this);
			connect(tick, &QTimer::timeout, this, [this, tick] {
				tick->setInterval(int(live_sample(*live)));
				for (auto &l : listRows)
					l.space->tick(live_read(*live, l.name));
			});
			// the first read only primes, and a second one ms later is noise
			tick->start(int(live_sample(*live)));
		}
		// a remote viewer can join or leave while the window is open
		auto *session = new QTimer(this);
		connect(session, &QTimer::timeout, this, [this] {
			if (follow_session(this->d))
				refresh();
		});
		session->start(int(session_check_ms()));
		search->setFocus();
	}

	Window(const Window &) = delete;
	Window &operator=(const Window &) = delete;
	Window(Window &&) = delete;
	Window &operator=(Window &&) = delete;
	~Window() override {
		qApp->removeEventFilter(this);
		quiet(this);
	}

	// Enter is OK and Esc is Cancel, even from inside a field or on a checkbox.
	// A focused button takes Enter as a press, as in any dialog.
	bool eventFilter(QObject *obj, QEvent *ev) override {
		if (ev->type() != QEvent::KeyPress)
			return false;
		auto *w = qobject_cast<QWidget *>(obj);
		if (!w || w->window() != this)
			return false;
		const auto *k = static_cast<QKeyEvent *>(ev);
		const int key = k->key();
		if (k->matches(QKeySequence::Find)) {
			search->setFocus(Qt::ShortcutFocusReason);
			search->selectAll();
			return true;
		}
		if (obj == search && searching() && (key == Qt::Key_Up || key == Qt::Key_Down)) {
			if (const int n = results->count(); n > 0)
				results->setCurrentRow(std::clamp(results->currentRow() + (key == Qt::Key_Up ? -1 : 1), 0, n - 1));
			return true;
		}
		if ((key == Qt::Key_Tab || key == Qt::Key_Backtab) && (k->modifiers() & Qt::ControlModifier)) {
			stepTab(key == Qt::Key_Backtab || (k->modifiers() & Qt::ShiftModifier) ? -1 : 1);
			return true;
		}
		// or the tab list takes them as a page jump, to its first or last line
		if ((key == Qt::Key_PageDown || key == Qt::Key_PageUp) && (k->modifiers() & Qt::ControlModifier)) {
			stepTab(key == Qt::Key_PageUp ? -1 : 1);
			return true;
		}
		if (key == Qt::Key_Escape) {
			// the first Esc only empties the search box
			if (!search->text().isEmpty()) {
				search->clear();
				search->setFocus(Qt::OtherFocusReason);
			} else
				reject();
			return true;
		}
		if (key != Qt::Key_Return && key != Qt::Key_Enter)
			return false;
		if ((obj == search || obj == results) && searching()) {
			goTo(results->currentRow());
			return true;
		}
		// the dialog would give Enter on a button that isn't auto default to OK
		if (qobject_cast<QPushButton *>(obj) || qobject_cast<QToolButton *>(obj)) {
			static_cast<QAbstractButton *>(obj)->click();
			return true;
		}
		// leaving a field is what commits a half-typed value
		if (QWidget *f = focusWidget())
			f->clearFocus();
		if (save())
			accept();
		return true;
	}

	void showEvent(QShowEvent *e) override {
		QDialog::showEvent(e);
		fitFrame();
		// once the page is laid out, so it has room to scroll
		if (pendingScroll >= 0)
			QTimer::singleShot(0, this, [this, to = std::exchange(pendingScroll, -1)] {
				QCoreApplication::sendPostedEvents(nullptr, QEvent::LayoutRequest);
				if (QScrollArea *s = pageScroll())
					s->verticalScrollBar()->setValue(to);
			});
	}

	// every way out, for the next window to go back to
	void done(int r) override {
		if (const int at = tabList->currentRow(); at >= 0) {
			const QScrollArea *s = pageScroll();
			keep_place(d, linePaths[size_t(at)].toStdString(), linePaths[size_t(shownLine)].toStdString(),
				s ? s->verticalScrollBar()->value() : 0);
		}
		QDialog::done(r);
	}

	// the scroll area of the page under the tab picked, with search results
	// over it or not
	QScrollArea *pageScroll() const {
		QWidget *page = pages->currentWidget();
		if (auto *s = qobject_cast<QScrollArea *>(page))
			return s;
		const auto *stack = page ? page->findChild<QStackedWidget *>(QString(), Qt::FindDirectChildrenOnly) : nullptr;
		return stack ? qobject_cast<QScrollArea *>(stack->currentWidget()) : nullptr;
	}
	void moveEvent(QMoveEvent *e) override {
		QDialog::moveEvent(e);
		fitFrame();
	}
	// The window opens sized to the screen, and then the frame pushes the
	// buttons off the bottom. So once the frame is known, take it off the size
	// and keep the window on screen.
	void fitFrame() {
		const QMargins frame = windowHandle() ? windowHandle()->frameMargins() : QMargins();
		const QScreen *sc = screen();
		if (framed || frame.isNull() || !sc)
			return;
		framed = true;
		const QRect room = sc->availableGeometry();
		resize(fitSize(size(), room, frame));
		const QSize full = size().grownBy(frame);
		const int x = std::max(room.left(), std::min(pos().x(), room.x() + room.width() - full.width()));
		const int y = std::max(room.top(), std::min(pos().y(), room.y() + room.height() - full.height()));
		if (QPoint(x, y) != pos())
			move(x, y);
	}

	int tabCount() const { return tabList->count(); }
	std::string tabText(int i) const { return tabList->item(i)->text().toStdString(); }
	std::vector<std::string> dimLines() const {
		std::vector<std::string> out;
		for (int i = 0; i < tabList->count(); i++)
			if (tabList->item(i)->background().style() != Qt::NoBrush)
				out.push_back(tabList->item(i)->text().trimmed().toStdString());
		return out;
	}
	std::vector<std::string> shownRows() const {
		std::vector<std::string> ids;
		for (const auto &r : rows) {
			QWidget *w = r->control ? r->control : r->label;
			if (w && w->isVisible())
				ids.push_back(r->id());
		}
		return ids;
	}
	std::vector<std::string> buttonTexts() const {
		std::vector<std::string> out;
		out.reserve(bottom.size());
		for (auto *b : bottom)
			out.push_back(b->text().toStdString());
		return out;
	}
	// the first color box, or the first whole number box at 10 or more that
	// isn't grayed
	QWidget *firstBox(bool number) const {
		for (const auto &r : rows) {
			if (number && r->spin && r->spin->isEnabled() && r->info.whole && r->spin->value() >= 10)
				return r->spin;
			if (!number && r->chip)
				return r->line;
		}
		return nullptr;
	}
	const Row *firstSlider() const {
		const auto r = std::ranges::find_if(rows, [](auto &row) { return row->slider != nullptr; });
		return r == rows.end() ? nullptr : r->get();
	}
	// the most common color in the page that scrolls, in the tab list, and in
	// the rest of the window, as drawn
	std::tuple<QColor, QColor, QColor> shadesNow() {
		const QImage img = grab().toImage();
		QRect inside;
		QRect area;
		for (auto *s : findChildren<QScrollArea *>())
			if (s->isVisible()) {
				inside = QRect(s->viewport()->mapTo(this, QPoint()), s->viewport()->size());
				area = QRect(s->mapTo(this, QPoint()), s->size());
			}
		const QRect tabs(tabList->mapTo(this, QPoint()), tabList->size());
		const QRect tabsInside(tabList->viewport()->mapTo(this, QPoint()), tabList->viewport()->size());
		std::map<QRgb, int> in;
		std::map<QRgb, int> list;
		std::map<QRgb, int> out;
		for (int y = 0; y < img.height(); y++)
			for (int x = 0; x < img.width(); x++) {
				const QPoint at(x, y);
				if (inside.contains(at))
					in[img.pixel(at)]++;
				else if (tabsInside.contains(at))
					list[img.pixel(at)]++;
				else if (!area.contains(at) && !tabs.contains(at))
					out[img.pixel(at)]++;
			}
		auto most = [](const std::map<QRgb, int> &seen) {
			auto top = std::ranges::max_element(seen, [](auto &a, auto &b) { return a.second < b.second; });
			return top == seen.end() ? QColor() : QColor(top->first);
		};
		return {most(in), most(list), most(out)};
	}
	bool applyOn() const { return applyButton->isEnabled(); }
	void commitTyped() { takeTyped(); }
	bool saveNow() { return save(); }
	void askThemeName(bool rename) { nameTheme(rename ? "Rename theme" : "Save theme as", QString(), rename); }
	bool isLeaf(int i) const { return leaf[size_t(lineTab[size_t(i)])]; }
	void select(int i) { tabList->setCurrentRow(i); }
	QLineEdit *searchBox() const { return search; }
	QListWidget *pageList() const { return tabList; }
	const std::vector<QPointer<QWidget>> &wheelGuarded() const { return wheel->guarded; }
	QListWidget *resultList() const { return results; }
	bool searching() const { return area->currentIndex() == 1; }
	bool noMatchShown() const { return noMatch->isVisible(); }
	// whether a flash is lit over the middle of `w`
	bool flashOver(const QWidget *w) const {
		if (!flash || !w || !flash->parentWidget()->isAncestorOf(w))
			return false;
		return flash->geometry().contains(w->mapTo(flash->parentWidget(), w->rect().center()));
	}
	bool flashing() const { return !flash.isNull(); }

	// Neither can be undone, so No is the default (style guide, Message boxes).
	bool askDelete(const QString &name) {
		return showBox(this, QMessageBox::Question, "Delete theme", QString("Delete the theme %1?").arg(name),
				   QMessageBox::Yes | QMessageBox::No, QMessageBox::No) == QMessageBox::Yes;
	}

	bool askReset() {
		return showBox(this, QMessageBox::Question, "Reset history",
				   "This deletes the saved history of every panel item, including ones that "
				   "aren't on screen, whether Keep across restarts is on or off.\n\nReset history?",
				   QMessageBox::Yes | QMessageBox::No, QMessageBox::No) == QMessageBox::Yes;
	}

	std::string selectedText() const { return tabList->currentItem()->text().toStdString(); }
	void moveGraph(int from, int to) { moveTo(from, to); }
	std::unique_ptr<ColorPicker> firstPicker() {
		for (auto &r : rows)
			if (r->chip)
				return picker(*r);
		return nullptr;
	}
	// chips restyled by a refresh with nothing changed, then by one after the
	// first color row is set to `color`
	std::vector<int> chipRestyles(const std::string &color) {
		StyleCount count;
		for (auto &r : rows)
			if (r->chip)
				r->chip->installEventFilter(&count);
		refresh();
		const int still = std::exchange(count.n, 0);
		const auto r = std::ranges::find_if(rows, [](auto &row) { return row->chip != nullptr; });
		if (r != rows.end())
			set_text(d, (*r)->id(), color);
		refresh();
		return {still, count.n};
	}

	// tips set and layouts asked for by a refresh with nothing changed, on
	// each page in turn, then the tips set by one after setting `id` to
	// `number`
	std::vector<int> refreshChurn(const std::string &id, double number) {
		EventCount tips(QEvent::ToolTipChange);
		EventCount layouts(QEvent::LayoutRequest);
		// on each widget, since an app's filters see only the first app's thread
		QList<QWidget *> all = findChildren<QWidget *>();
		all.push_back(this);
		for (QWidget *w : all) {
			w->installEventFilter(&tips);
			w->installEventFilter(&layouts);
		}
		int stillTips = 0;
		int stillLayouts = 0;
		for (int i = 0; i < tabCount(); i++) {
			select(i);
			// A layout can ask for another as it settles, and a timer or the
			// screen can post one any time, so loop until a pass doesn't ask for
			// any and none are waiting.
			for (int k = 0; k < 50; k++) {
				layouts.reset();
				QApplication::processEvents();
				QCoreApplication::sendPostedEvents(nullptr, QEvent::LayoutRequest);
				if (layouts.n == 0)
					break;
			}
			tips.reset();
			layouts.reset();
			refresh();
			// only what the refresh asked for, with no timer or screen event
			// run in between
			QCoreApplication::sendPostedEvents(nullptr, QEvent::LayoutRequest);
			stillTips += tips.n;
			stillLayouts += layouts.n;
			if (tips.n + layouts.n == 0)
				continue;
			const QString what = QString("%1 tips, on %2, and %3 layouts, on %4")
									 .arg(tips.n)
									 .arg(tips.got.mid(0, 10).join(", "))
									 .arg(layouts.n)
									 .arg(layouts.got.mid(0, 10).join(", "));
			qWarning().noquote() << "refresh with nothing changed, page" << i << what;
		}
		tips.n = 0;
		set_number(d, id, number);
		refresh();
		QApplication::processEvents();
		return {stillTips, stillLayouts, tips.n};
	}

	// microseconds per call, of `times` refreshes and then `times` steps of
	// the first slider with the events they post
	std::vector<double> refreshTimes(int times) {
		std::vector<double> out;
		out.reserve(size_t(times) * 2);
		QElapsedTimer t;
		for (int i = 0; i < times; i++) {
			t.start();
			refresh();
			out.push_back(double(t.nsecsElapsed()) / 1000);
		}
		const auto r = std::ranges::find_if(rows, [](auto &row) { return row->slider != nullptr; });
		for (int i = 0; r != rows.end() && i < times; i++) {
			t.start();
			(*r)->slider->setValue(((*r)->slider->value() + (SLIDER_STEPS / 7)) % SLIDER_STEPS);
			QApplication::processEvents();
			out.push_back(double(t.nsecsElapsed()) / 1000);
		}
		return out;
	}

	// One round of the window soak: the live graphs read and drawn, the
	// next tab, the first slider stepped, the first color set, and now and
	// then a Randomize, the color picker and a save.
	void soakRound(std::size_t round, double step) {
		live_skip(*live, step);
		live_sample(*live);
		for (auto &l : listRows) {
			l.space->tick(live_read(*live, l.name));
			l.space->grab();
		}
		select(int(round % std::size_t(tabCount())));
		const auto slider = std::ranges::find_if(rows, [](auto &row) { return row->slider != nullptr; });
		if (slider != rows.end())
			(*slider)->slider->setValue(((*slider)->slider->value() + (SLIDER_STEPS / 7)) % SLIDER_STEPS);
		const auto chip = std::ranges::find_if(rows, [](auto &row) { return row->chip != nullptr; });
		if (chip != rows.end())
			set_text(d, (*chip)->id(), round % 2 == 0 ? "#3060c0" : "#c06030");
		refresh();
		if (round % 10 == 0) {
			randomize_theme(d);
			refresh();
			if (auto pick = firstPicker()) {
				pick->show();
				QApplication::processEvents();
				pick->reject();
			}
		}
		if (round % 50 == 0)
			saveNow();
		QApplication::processEvents();
		QCoreApplication::sendPostedEvents(nullptr, QEvent::DeferredDelete);
	}

	std::vector<std::string> greyed() const {
		std::vector<std::string> ids;
		for (const auto &r : rows)
			if (r->control && !r->control->isEnabled() && !(r->lineLabel && r->lineLabel->isEnabled()))
				ids.push_back(r->id());
		return ids;
	}

	// "id|tip" for each tip in a grayed row that doesn't start with why
	std::vector<std::string> greyedTipsWithoutWhy() const {
		std::vector<std::string> out;
		for (const auto &r : rows) {
			if (!r->control || r->control->isEnabled())
				continue;
			const QString why = qs(row_state(d, r->info.id).why);
			QList<QWidget *> ws{r->control};
			ws += r->control->findChildren<QWidget *>();
			for (QWidget *w : {static_cast<QWidget *>(r->label), static_cast<QWidget *>(r->lineLabel)})
				if (w)
					ws += w;
			for (QWidget *w : ws)
				if (!w->toolTip().isEmpty() && (why.isEmpty() || !w->toolTip().startsWith(why)))
					out.push_back(r->id() + "|" + w->toolTip().toStdString());
		}
		return out;
	}

	// the graph list row or Colors section `w` sits in, or ""
	std::string groupOf(const QWidget *w) const {
		for (const auto &l : listRows)
			for (const QWidget *c : l.cells())
				if (c == w || c->isAncestorOf(w))
					return l.name;
		for (const auto &s : sections)
			if (s.box->isAncestorOf(w))
				return s.graph;
		return {};
	}
	// where Tab starts in the graph list, or on Colors
	QWidget *firstStop(bool colors) const {
		if (!colors)
			return listRows.empty() ? nullptr : listRows[0].show->check;
		for (int i = 0; sectionList && i < sectionList->count(); i++)
			for (auto *w : sectionList->itemAt(i)->widget()->findChildren<QWidget *>())
				if ((w->focusPolicy() & Qt::TabFocus) && !w->focusProxy() && w->isVisible() && w->isEnabled())
					return w;
		return nullptr;
	}

	// graph width and x, and the width box's x, per graph list row
	std::vector<int> listPlaces() const {
		std::vector<int> out;
		for (const auto &l : listRows)
			for (const int v : {l.space->width(), l.space->x(), l.width->control->x()})
				out.push_back(v);
		return out;
	}

	// "graph left right" per section from the top, as sections_after_move gives
	std::vector<std::string> sectionPlaces() const {
		std::vector<std::pair<int, std::string>> found;
		for (const auto &s : sections) {
			int left = 0;
			int right = INT_MAX;
			for (const auto &r : rows) {
				// the lead line spans both columns
				if (r->info.section != s.graph || r.get() == s.title || (r->grid && r->grid == s.lead))
					continue;
				for (QWidget *w : {static_cast<QWidget *>(r->label), r->control, static_cast<QWidget *>(r->revert),
						 static_cast<QWidget *>(r->head)}) {
					if (!w || !w->isVisibleTo(s.box))
						continue;
					const int x = w->mapTo(s.box, QPoint()).x();
					if (r->info.beside)
						right = std::min(right, x);
					else
						left = std::max(left, x + w->width());
				}
			}
			found.emplace_back(s.box->y(), s.graph + " " + std::to_string(left) + " " + std::to_string(right));
		}
		std::ranges::sort(found);
		std::vector<std::string> out;
		out.reserve(found.size());
		for (auto &f : found)
			out.push_back(f.second);
		return out;
	}

	// "id left mid control right revert lead" per row shown with a label, in
	// the window: its label's left edge and middle line, its control's left
	// edge, the right edge of its last part, such as a color's hex box or the
	// theme's dropdown, its revert's left edge, and its line label's, or -1
	std::vector<std::string> rowSpots() const {
		std::vector<std::string> out;
		for (const auto &r : rows) {
			if (!r->label || !r->label->isVisible())
				continue;
			const QRect l(r->label->mapTo(this, QPoint(0, 0)), r->label->size());
			const int c = r->control->mapTo(this, QPoint(0, 0)).x();
			const QWidget *last = r->line ? static_cast<QWidget *>(r->line) : r->control;
			if (r->info.chooser && r->combo)
				last = r->combo;
			if (!r->radios.empty())
				last = r->radios.back();
			const int right = last->mapTo(this, QPoint(last->width(), 0)).x();
			const int back = r->revert ? r->revert->mapTo(this, QPoint(0, 0)).x() : -1;
			const int lead = r->lineLabel ? r->lineLabel->mapTo(this, QPoint(0, 0)).x() : -1;
			out.push_back(r->id() + " " + std::to_string(l.left()) + " " + std::to_string(l.center().y()) + " " +
				std::to_string(c) + " " + std::to_string(right) + " " + std::to_string(back) + " " +
				std::to_string(lead));
		}
		return out;
	}

	// "name left mid ..." per graph list row, for each of its cells in order
	std::vector<std::string> listCells() const {
		std::vector<std::string> out;
		for (const auto &l : listRows) {
			std::string line = l.name;
			for (const QWidget *c : l.cells()) {
				const QRect at(c->mapTo(this, QPoint(0, 0)), c->size());
				line += " " + std::to_string(at.left()) + " " + std::to_string(at.center().y());
			}
			out.push_back(line);
		}
		return out;
	}

	// "graph left right" per section: how far down its box the left column's
	// first row under the colors mode starts, and the right column's first
	std::vector<std::string> sectionTops() const {
		std::vector<std::string> out;
		for (const auto &s : sections) {
			std::array<int, 2> top{-1, -1};
			for (const auto &r : rows) {
				if (r->info.section != s.graph || r.get() == s.title)
					continue;
				const size_t side = r->info.beside ? 1 : 0;
				int y = INT_MAX;
				for (QWidget *w : {static_cast<QWidget *>(r->head), static_cast<QWidget *>(r->label), r->control,
						 static_cast<QWidget *>(r->revert)})
					if (w && w->isVisibleTo(s.box))
						y = std::min(y, w->mapTo(s.box, QPoint()).y());
				if (y == INT_MAX)
					continue;
				// the mode and what joins its line sit above both columns
				if (r->grid && r->grid == s.lead)
					continue;
				if (top[side] < 0)
					top[side] = y;
			}
			out.push_back(s.graph + " " + std::to_string(top[0]) + " " + std::to_string(top[1]));
		}
		return out;
	}

	// what Tab is on, for the tests: a row's id, with " revert" for its
	// revert and ":" and the text for a button in it, a graph list row's
	// revert or grip, the search box, the tab list or a bottom button
	std::string stopName(const QWidget *f) const {
		if (!f)
			return "none";
		if (f == search)
			return "search";
		if (f == tabList)
			return "tabs";
		for (auto *b : bottom)
			if (f == b)
				return QString(b->text()).remove('&').toStdString();
		for (const auto &l : listRows) {
			if (f == l.revert)
				return l.name + " revert";
			if (f == l.grip)
				return l.name + " grip";
		}
		for (const auto &r : rows) {
			if (f == r->revert)
				return r->id() + " revert";
			if (!r->control || (f != r->control && !r->control->isAncestorOf(f)))
				continue;
			const auto *b = qobject_cast<const QPushButton *>(f);
			return b && !b->text().isEmpty() ? r->id() + ":" + b->text().toStdString() : r->id();
		}
		return f->metaObject()->className();
	}

	// the shown page's scroll area, as "view content": the height it shows and
	// the height its page asks for
	std::string scrollNow() const {
		for (auto *s : findChildren<QScrollArea *>())
			if (s->isVisible())
				return std::to_string(s->viewport()->height()) + " " + std::to_string(s->widget()->sizeHint().height());
		return "0 0";
	}

private:
	Dialog &d;
	rust::Box<Live> live;
	bool framed = false;
	// every widget is in the window, so Tab can be ordered
	bool laidOut = false;
	WheelToPage *wheel = new WheelToPage(this);
	std::vector<std::unique_ptr<Row>> rows;
	// per tab of the spec
	std::vector<int> tabPage;
	std::vector<bool> leaf;
	// the spec's tab on each line of the tab list, and the line over it
	std::vector<int> lineTab;
	std::vector<int> lineUp;
	struct SubPage {
		QStackedWidget *stack = nullptr;
		int index = 0;
	};
	std::vector<SubPage> subPage;
	// per parent line, the sub-tab line it showed last
	std::map<int, int> lastSub;
	int shownLine = 0;
	// as "Themes/Outline", per line
	std::vector<QString> linePaths;
	// where the page goes once it's shown, from the window before
	int pendingScroll = -1;

	// A window opened within a minute of the last one's close goes back to
	// its tab, sub-tab, and scroll.
	void goBack() {
		const WindowPlace was = place_kept(d);
		if (!was.found)
			return;
		const auto line = [this](const rust::String &path) {
			const auto at = std::ranges::find(linePaths, qs(path));
			return at == linePaths.end() ? -1 : int(at - linePaths.begin());
		};
		const int picked = line(was.tab);
		const int shown = line(was.shown);
		if (picked < 0)
			return;
		if (shown >= 0 && lineUp[size_t(shown)] == picked)
			lastSub[picked] = shown;
		tabList->setCurrentRow(picked);
		pendingScroll = was.scroll;
	}
	QPushButton *saveTheme = nullptr;
	QPushButton *renameTheme = nullptr;
	QPushButton *deleteTheme = nullptr;
	QListWidget *tabList = nullptr;
	QStackedWidget *pages = nullptr;
	QPushButton *applyButton = nullptr;
	QPushButton *resetButton = nullptr;
	std::vector<QPushButton *> bottom;

	// One graph per row, first drawn first, in the order they're placed.
	struct ListRow {
		std::string name;
		Row *show = nullptr;
		Row *width = nullptr;
		Row *sample = nullptr;
		Row *time = nullptr;
		Row *vertical = nullptr;
		LiveGraph *space = nullptr;
		QToolButton *revert = nullptr;
		Gripper *grip = nullptr;
		std::array<QWidget *, 8> cells() const {
			return {show->control, space, width->control, sample->control, time->control, vertical->control, revert,
				grip};
		}
	};
	QWidget *list = nullptr;
	QGridLayout *listGrid = nullptr;
	std::vector<ListRow> listRows;

	QLineEdit *search = nullptr;
	// the pages, or the results in their place
	QStackedWidget *area = nullptr;
	QListWidget *results = nullptr;
	QLabel *noMatch = nullptr;
	rust::Vec<SearchHit> hits;
	QPointer<QWidget> flash;

	QWidget *buildResults() {
		auto *w = new QWidget;
		w->setAutoFillBackground(true);
		shade(w, true);
		auto *v = new QVBoxLayout(w);
		v->setContentsMargins(0, 0, 0, 0);
		noMatch = new QLabel("No setting matches");
		noMatch->setContentsMargins(12, 12, 12, 12);
		noMatch->hide();
		results = new QListWidget;
		results->setAccessibleName("Search results");
		results->setItemDelegate(new HitDelegate(results));
		results->setFrameShape(QFrame::NoFrame);
		results->setMouseTracking(true);
		shade(results, true);
		softenSelection(results);
		// the pointer picks, as in an open dropdown
		connect(results, &QListWidget::itemEntered, this, [this](QListWidgetItem *it) { results->setCurrentItem(it); });
		connect(results, &QListWidget::itemClicked, this, [this](QListWidgetItem *it) { goTo(results->row(it)); });
		v->addWidget(noMatch);
		v->addWidget(results, 1);
		return w;
	}

	void runSearch(const QString &text) {
		const bool on = !text.trimmed().isEmpty();
		hits = on ? search_hits(d, text.toStdString()) : rust::Vec<SearchHit>();
		results->clear();
		for (const auto &h : hits) {
			QStringList parts;
			for (const auto &p : h.parts)
				parts.push_back(qs(p));
			QList<int> marks;
			for (const int m : h.marks)
				marks.push_back(m);
			// the plain text is what a screen reader reads
			auto *it = new QListWidgetItem(parts.join(" > "));
			it->setData(HitDelegate::PARTS, parts);
			it->setData(HitDelegate::MARKED, h.marked);
			it->setData(HitDelegate::MARKS, QVariant::fromValue(marks));
			results->addItem(it);
		}
		if (results->count() > 0)
			results->setCurrentRow(0);
		noMatch->setVisible(on && hits.empty());
		area->setCurrentIndex(on ? 1 : 0);
	}

	void leaveSearch() {
		if (search && !search->text().isEmpty())
			search->clear();
	}

	// Opens result `k`'s tab, scrolls its row into view, puts the keyboard on
	// its control and lights the row for a moment. The box empties first.
	void goTo(int k) {
		if (k < 0 || size_t(k) >= hits.size())
			return;
		const int tab = hits[size_t(k)].tab;
		// copies, since clearing the box runs the search again and replaces hits
		const rust::String id = hits[size_t(k)].id;
		search->clear();
		int line = -1;
		for (size_t i = 0; i < lineTab.size(); i++)
			if (lineTab[i] == tab)
				line = int(i);
		if (line < 0)
			return;
		if (tabList->currentRow() == line)
			showTab(line);
		else
			tabList->setCurrentRow(line);
		QCoreApplication::sendPostedEvents(nullptr, QEvent::LayoutRequest);
		Row *r = id.empty() ? nullptr : rowFor(id);
		if (!r) {
			const SubPage &sub = subPage[size_t(tab)];
			QWidget *page = leaf[size_t(tab)] && sub.stack ? sub.stack->widget(sub.index) : pages->currentWidget();
			QWidget *first = page ? nextStop(page) : nullptr;
			(first && page->isAncestorOf(first) ? first : static_cast<QWidget *>(tabList))
				->setFocus(Qt::TabFocusReason);
			return;
		}
		const auto [on, spot] = rowArea(*r);
		if (!on || spot.isEmpty())
			return;
		scrollTo(on, spot);
		if (QWidget *f = focusOf(*r))
			f->setFocus(Qt::TabFocusReason);
		if (flash)
			flash->deleteLater();
		flash = new Flash(on, spot);
	}

	// the first control after `from` that Tab stops on
	QWidget *nextStop(QWidget *from) const {
		for (QWidget *w = from->nextInFocusChain(); w && w != from && w != this; w = w->nextInFocusChain())
			if ((w->focusPolicy() & Qt::TabFocus) && !w->focusProxy() && w->isVisible() && w->isEnabled())
				return w;
		return nullptr;
	}

	QWidget *focusOf(const Row &r) const {
		if (!r.radios.empty()) {
			const auto on = std::ranges::find_if(r.radios, [](auto *b) { return b->isChecked(); });
			return on == r.radios.end() ? r.radios.front() : *on;
		}
		for (QWidget *w : {static_cast<QWidget *>(r.slider), static_cast<QWidget *>(r.line),
				 static_cast<QWidget *>(r.combo), static_cast<QWidget *>(r.spin), static_cast<QWidget *>(r.check)})
			if (w)
				return w;
		return r.head ? nextStop(r.head) : r.control;
	}

	// what the row's parts sit in, and the rect they take up there: a whole
	// line of the graph list, a heading with its rule, or a row's label to
	// its revert
	std::pair<QWidget *, QRect> rowArea(const Row &r) const {
		for (const auto &l : listRows)
			for (const Row *x : {l.show, l.width, l.sample, l.time, l.vertical})
				if (x == &r) {
					QRect all;
					for (const QWidget *c : l.cells())
						all |= QRect(c->mapTo(list, QPoint()), c->size());
					return {list, all};
				}
		if (r.head)
			return {r.head->parentWidget(), r.head->geometry() | (r.rule ? r.rule->geometry() : QRect())};
		QWidget *on = r.control ? r.control->parentWidget() : nullptr;
		QRect all;
		for (QWidget *w : {static_cast<QWidget *>(r.lineLabel), static_cast<QWidget *>(r.label), r.control,
				 static_cast<QWidget *>(r.revert)})
			if (w && on && on->isAncestorOf(w) && w->isVisible())
				all |= QRect(w->mapTo(on, QPoint()), w->size());
		return {on, all};
	}

	// a third of the way down, unless it's in full view already
	static void scrollTo(QWidget *on, const QRect &spot) {
		for (QWidget *p = on; p; p = p->parentWidget()) {
			auto *s = qobject_cast<QScrollArea *>(p);
			if (!s)
				continue;
			QWidget *page = s->widget();
			if (!page || (page != on && !page->isAncestorOf(on)))
				return;
			const QRect at(on->mapTo(page, spot.topLeft()), spot.size());
			QScrollBar *bar = s->verticalScrollBar();
			const int h = s->viewport()->height();
			if (at.top() < bar->value() || at.bottom() > bar->value() + h)
				bar->setValue(at.top() - (h / 3));
			return;
		}
	}

	// A tab with tabs under it shows the one it last showed in this window,
	// or its first one, as listed.
	void showTab(int i) {
		if (i < 0)
			return;
		const auto kept = lastSub.find(i);
		const int sub = kept == lastSub.end() ? i + 1 : kept->second;
		int j = tabPage[size_t(lineTab[size_t(i)])] < 0 ? sub : i;
		for (; j < tabList->count(); j++) {
			const auto t = size_t(lineTab[size_t(j)]);
			if (tabPage[t] < 0)
				continue;
			pages->setCurrentIndex(tabPage[t]);
			SubPage s = subPage[t];
			int shown = j;
			if (!leaf[t] && sub < tabList->count())
				if (const SubPage &next = subPage[size_t(lineTab[size_t(sub)])]; s.stack && next.stack == s.stack) {
					s = next;
					shown = sub;
				}
			if (s.stack)
				s.stack->setCurrentIndex(s.index);
			if (const int up = lineUp[size_t(shown)]; up >= 0)
				lastSub[up] = shown;
			shownLine = shown;
			lightAlong(i, shown);
			return;
		}
	}

	// Ctrl+Tab goes page by page, as a tab bar does, so a parent that only
	// shows its first sub-tab isn't a stop of its own.
	void stepTab(int by) {
		const int n = tabList->count();
		for (int i = tabList->currentRow(), left = n; left > 0; left--) {
			i = (i + by + n) % n;
			if (isLeaf(i)) {
				tabList->setCurrentRow(i);
				return;
			}
		}
	}

	// The line picked keeps the highlight. The sub-tab it shows and the tabs
	// over either get a dimmer one, so Themes stays lit under a sub-tab.
	void lightAlong(int picked, int shown) {
		std::vector<bool> on(size_t(tabList->count()), false);
		for (const int k : {picked, shown})
			for (int up = k; up >= 0; up = lineUp[size_t(up)])
				on[size_t(up)] = true;
		on[size_t(picked)] = false;
		const QPalette pal = tabList->palette();
		const QColor base = pal.color(QPalette::Base);
		const QColor pick = pal.color(QPalette::Highlight);
		auto mix = [](float a, float b) { return a + ((b - a) * 0.45F); };
		const QBrush dim(QColor::fromRgbF(mix(base.redF(), pick.redF()), mix(base.greenF(), pick.greenF()),
			mix(base.blueF(), pick.blueF())));
		for (int k = 0; k < tabList->count(); k++)
			tabList->item(k)->setBackground(on[size_t(k)] ? dim : QBrush());
	}

	// One graph's colors on a page of them: its own rows on the left, and the
	// ones beside them on the right.
	struct Section {
		std::string graph;
		QWidget *box = nullptr;
		Row *title = nullptr;
		QGridLayout *outer = nullptr;
		// the first row on the left, its colors mode, over both columns
		QGridLayout *lead = nullptr;
		int leadLine = 0;
		bool leadDone = false;
		std::array<QGridLayout *, 2> side{};
		std::array<int, 2> line{};
	};
	std::vector<Section> sections;
	QVBoxLayout *sectionList = nullptr;
	// the last row placeRow put on a line, for a same_line row to join
	Row *lastPlaced = nullptr;

	// Sections follow the graph order, before Apply too.
	void orderSections() {
		if (!sectionList)
			return;
		std::vector<QWidget *> want;
		for (auto &name : section_order(d))
			for (auto &s : sections)
				if (s.graph == std::string(name))
					want.push_back(s.box);
		// one with no graph in the list still has to sit somewhere
		for (auto &s : sections)
			if (std::ranges::find(want, s.box) == want.end())
				want.push_back(s.box);
		std::vector<QWidget *> now;
		now.reserve(size_t(sectionList->count()));
		for (int i = 0; i < sectionList->count(); i++)
			now.push_back(sectionList->itemAt(i)->widget());
		if (now == want)
			return;
		for (auto *w : want)
			sectionList->removeWidget(w);
		for (auto *w : want)
			sectionList->addWidget(w);
		orderTabs();
	}

	// Whatever the mode shows first on the left sits level with the top of
	// the right column, Background. So the first thing shown in a column
	// has no gap over it, and a heading's gap goes over both columns.
	void lineUpSections() {
		for (auto &s : sections) {
			std::array<bool, 2> above{};
			bool headFirst = false;
			for (auto &rp : rows) {
				const Row &r = *rp;
				size_t side = 2;
				if (r.grid == s.side[0])
					side = 0;
				else if (r.grid == s.side[1])
					side = 1;
				if (side == 2)
					continue;
				QWidget *w = r.head ? static_cast<QWidget *>(r.head) : r.label;
				if (!w || w->isHidden())
					continue;
				if (side == 0 && !above[0])
					headFirst = r.head != nullptr;
				if (r.head && r.gap >= 0)
					setMinHeight(r.grid, r.gap, above[side] ? HEAD_GAP : 0);
				above[side] = true;
			}
			setMinHeight(s.outer, 3, s.lead && headFirst ? HEAD_GAP : 0);
		}
	}

	// A section's colors are short, so the room goes after its reverts,
	// which then sit by what they reset.
	static QGridLayout *rowGrid(QWidget *on, bool section = false) {
		auto *grid = new QGridLayout(on);
		grid->setColumnStretch(section ? 3 : 1, 1);
		grid->setVerticalSpacing(6);
		return grid;
	}

	// The section a row goes in, made on its first row, which titles it when
	// it's a heading.
	Section &sectionOf(Row &r, QGridLayout *grid, int &line) {
		for (auto &s : sections)
			if (s.graph == std::string(r.info.section))
				return s;
		if (!sectionList) {
			auto *holder = new QWidget;
			sectionList = new QVBoxLayout(holder);
			sectionList->setContentsMargins(0, 0, 0, 0);
			sectionList->setSpacing(HEAD_GAP);
			grid->addWidget(holder, line++, 0, 1, 3);
		}
		Section s{.graph = std::string(r.info.section)};
		s.box = new QWidget;
		auto *g = new QGridLayout(s.box);
		s.outer = g;
		g->setContentsMargins(0, 0, 0, 0);
		g->setColumnStretch(0, 1);
		g->setColumnStretch(1, 1);
		g->setHorizontalSpacing(3 * HEAD_GAP / 2);
		if (r.info.control == ControlKind::Heading) {
			auto *h = new QLabel(qs(r.info.label));
			h->setFont(marked(h->font()));
			auto *rule = new QFrame;
			rule->setFrameShape(QFrame::HLine);
			rule->setFrameShadow(QFrame::Sunken);
			g->addWidget(h, 0, 0, 1, 2);
			g->addWidget(rule, 1, 0, 1, 2);
			r.head = h;
			r.rule = rule;
			s.title = &r;
		}
		for (int side = 0; side < 2; side++) {
			auto *col = new QWidget;
			s.side[size_t(side)] = rowGrid(col, true);
			s.side[size_t(side)]->setContentsMargins(0, 0, 0, 0);
			g->addWidget(col, 4, side, Qt::AlignTop);
		}
		sectionList->addWidget(s.box);
		sections.push_back(s);
		return sections.back();
	}

	QWidget *buildPage(int tab, const TabInfo &info, bool scrolls) {
		const size_t sectionsBefore = sections.size();
		auto *page = new QWidget;
		auto *grid = rowGrid(page);
		int line = 0;
		for (auto &rp : rows) {
			Row &r = *rp;
			if (r.info.tab != tab)
				continue;
			if (r.info.in_list) {
				if (!list)
					grid->addWidget(buildList(), line++, 0, 1, 3);
				continue;
			}
			if (r.info.section.empty()) {
				placeRow(r, info, grid, line);
				continue;
			}
			Section &s = sectionOf(r, grid, line);
			if (s.title == &r)
				continue;
			const size_t side = r.info.beside ? 1 : 0;
			if (side == 0 && !std::exchange(s.leadDone, true) && r.info.control != ControlKind::Heading) {
				auto *top = new QWidget;
				s.lead = rowGrid(top, true);
				s.lead->setContentsMargins(0, 0, 0, 0);
				s.outer->addWidget(top, 2, 0, 1, 2, Qt::AlignTop);
				placeRow(r, info, s.lead, s.leadLine);
				continue;
			}
			placeRow(r, info, s.side[side], s.line[side], true);
		}
		if (!scrolls)
			return page;
		grid->setRowStretch(line, 1);
		auto *scroll = new FitScroll;
		scroll->ownHeight = sections.size() == sectionsBefore;
		scroll->setWidget(page);
		scroll->setWidgetResizable(true);
		scroll->setFrameShape(QFrame::NoFrame);
		// a stop that's only the page is one more Tab, and Tab scrolls to
		// whatever it stops on anyway
		scroll->setFocusPolicy(Qt::NoFocus);
		scroll->setAccessibleName(qs(info.label));
		shade(scroll, true);
		return scroll;
	}

	// A heading gets a gap over it, which a column's first one in a section
	// keeps for when a mode hides what's over it.
	void placeRow(Row &r, const TabInfo &info, QGridLayout *grid, int &line, bool inSection = false) {
		const QString label = qs(r.info.label);
		r.grid = grid;
		r.sided = inSection;
		if (r.info.control == ControlKind::Heading) {
			// a heading that only repeats the tab's name says nothing
			if (label == qs(info.label))
				return;
			auto *h = new QLabel(label);
			QFont f = h->font();
			f.setBold(true);
			h->setFont(f);
			auto *rule = new QFrame;
			rule->setFrameShape(QFrame::HLine);
			rule->setFrameShadow(QFrame::Sunken);
			if (line > 0 || inSection) {
				r.gap = line;
				grid->setRowMinimumHeight(line++, HEAD_GAP);
			}
			grid->addWidget(h, line++, 0, 1, -1);
			grid->addWidget(rule, line++, 0, 1, -1);
			r.head = h;
			r.rule = rule;
			lastPlaced = nullptr;
			return;
		}
		r.label = new QLabel(label);
		r.control = buildControl(r);
		r.revert = new QToolButton;
		r.revert->setIcon(QIcon::fromTheme("edit-undo", style()->standardIcon(QStyle::SP_BrowserReload)));
		r.revert->setAutoRaise(true);
		connect(r.revert, &QToolButton::clicked, this, [this, &r] {
			reset_row(d, r.id());
			refresh();
		});
		Row *prev = std::exchange(lastPlaced, &r);
		if (r.info.same_line && prev && prev->grid == grid) {
			QHBoxLayout *h = prev->joined ? prev->joined : lineFor(*prev, line - 1);
			r.label->setContentsMargins(12, 0, 2, 0);
			int at = h->count() - 1;
			h->insertWidget(at++, r.label);
			h->insertWidget(at++, r.control);
			h->insertWidget(at, r.revert);
			r.joined = h;
			r.lineName = prev->lineName;
			nameRow(r, spokenName(r));
			return;
		}
		r.label->setContentsMargins(16 * r.info.indent, 0, 12, 0);
		if (!r.info.line_label.empty()) {
			r.lineLabel = new QLabel(qs(r.info.line_label));
			r.lineLabel->setContentsMargins(16 * r.info.indent, 0, 12, 0);
			r.lineName = r.lineLabel->text();
			r.label->setContentsMargins(0, 0, 2, 0);
			grid->addWidget(r.lineLabel, line, 0);
		} else
			grid->addWidget(r.label, line, 0);
		nameRow(r, spokenName(r));
		// A section's grid already keeps each revert by its box.
		if (inSection || (spans(r) && !r.lineLabel)) {
			grid->addWidget(r.control, line, 1);
			grid->addWidget(r.revert, line, 2);
		} else
			lineFor(r, line);
		line++;
	}

	// Sliders and text boxes take the width, so their reverts line up at the
	// right edge. Anything shorter keeps its revert right after it, as the
	// boxes on a shared line do.
	static bool spans(const Row &r) { return r.slider || (r.line && !r.chip); }

	// A layout rather than a widget, so each label stays its box's sibling,
	// where a screen reader looks for it.
	static QHBoxLayout *lineFor(Row &r, int line) {
		auto *h = new QHBoxLayout;
		h->setContentsMargins(0, 0, 0, 0);
		r.grid->removeWidget(r.control);
		r.grid->removeWidget(r.revert);
		if (r.lineLabel)
			h->addWidget(r.label);
		h->addWidget(r.control);
		// the theme's revert resets only its dropdown, so it goes before the buttons
		if (auto *box = r.info.chooser && r.combo ? qobject_cast<QBoxLayout *>(r.control->layout()) : nullptr) {
			box->insertWidget(box->indexOf(r.combo) + 1, r.revert);
		} else
			h->addWidget(r.revert);
		h->addStretch(1);
		r.grid->addLayout(h, line, 1, 1, 2);
		r.joined = h;
		return h;
	}

	Row *rowFor(const rust::String &id) {
		for (auto &r : rows)
			if (r->info.id == id)
				return r.get();
		return nullptr;
	}

	// A row's label, after its graph's on Themes/Colors, where Low or Border
	// alone doesn't say whose.
	QString spokenName(const Row &r) const {
		QString label = r.lineName.isEmpty() ? qs(r.info.label) : r.lineName + " " + qs(r.info.label);
		for (const auto &s : sections)
			if (s.graph == std::string(r.info.section) && s.title)
				return qs(s.title->info.label) + " " + label;
		return label;
	}

	// What a screen reader calls each of the row's controls, which have no
	// text of their own. It finds a label only beside what it labels, so the
	// buddy is the control rather than a box inside it. A dropdown takes its label
	// from there, since Qt on Linux names it by its text.
	static void nameRow(Row &r, const QString &name) {
		if (r.label)
			r.label->setBuddy(r.control);
		for (QWidget *w : {static_cast<QWidget *>(r.slider), static_cast<QWidget *>(r.spin),
				 static_cast<QWidget *>(r.combo), static_cast<QWidget *>(r.line), r.control})
			if (w)
				w->setAccessibleName(name);
		if (r.check && r.check->text().isEmpty())
			r.check->setAccessibleName(name);
		if (r.chip)
			r.chip->setAccessibleName("Pick a color for " + name);
		if (r.revert)
			r.revert->setAccessibleName("Revert " + name);
	}

	// The rows under Graphs as one list: show, a space for the graph, width,
	// sample rate, time axis, vertical scale, revert and a gripper. The
	// grippers write the order.
	QWidget *buildList() {
		list = new QWidget;
		listGrid = new QGridLayout(list);
		listGrid->setContentsMargins(0, 0, 0, 0);
		listGrid->setColumnStretch(6, 1);
		for (auto &g : graph_rows(d)) {
			ListRow lr{.name = std::string(g.name),
				.show = rowFor(g.show),
				.width = rowFor(g.width),
				.sample = rowFor(g.sample),
				.time = rowFor(g.time),
				.vertical = rowFor(g.vertical)};
			if (!lr.show || !lr.width || !lr.sample || !lr.time || !lr.vertical)
				continue;
			for (Row *r : {lr.show, lr.width, lr.sample, lr.time, lr.vertical})
				r->control = buildControl(*r);
			const QString graph = qs(lr.show->info.label);
			lr.show->check->setText(graph);
			lr.space = new LiveGraph(*live, lr.name);
			lr.space->fit();
			lr.revert = new QToolButton;
			lr.revert->setIcon(QIcon::fromTheme("edit-undo", style()->standardIcon(QStyle::SP_BrowserReload)));
			lr.revert->setAutoRaise(true);
			lr.grip = new Gripper;
			lr.grip->setToolTip("Drag up or down to move this graph, or use Up and Down here. The top graph in the "
								"list goes first, on the left of a horizontal panel or at the top of a vertical one.");
			nameRow(*lr.width, graph + " width %");
			nameRow(*lr.sample, graph + " sample %");
			nameRow(*lr.time, graph + " time axis");
			nameRow(*lr.vertical, graph + " vertical scale");
			lr.space->setAccessibleName(graph);
			lr.revert->setAccessibleName("Revert " + graph);
			lr.grip->setAccessibleName("Move " + graph);
			const std::string name = lr.name;
			connect(lr.revert, &QToolButton::clicked, this, [this, name] {
				for (auto &l : listRows)
					if (l.name == name)
						for (Row *r : {l.show, l.width, l.sample, l.time, l.vertical})
							reset_row(d, r->id());
				refresh();
			});
			lr.grip->dragged = [this, name](QPoint at) { dragTo(name, list->mapFromGlobal(at).y()); };
			lr.grip->stepped = [this, name](int by) { moveBy(name, by); };
			listRows.push_back(lr);
		}
		auto *widthHead = new QLabel("Width %");
		auto *sampleHead = new QLabel("Sample %");
		auto *timeHead = new QLabel("Time axis");
		auto *verticalHead = new QLabel("Vertical scale");
		// about the column, since a row's tip names its graph and how it was set
		widthHead->setToolTip("How wide each graph is, as a percentage of Width px default on the General tab. On a "
							  "vertical panel it's how tall.");
		sampleHead->setToolTip("How often each graph is read and redrawn, as a percentage of Sample ms default, on "
							   "the General tab. At 200% it's read half as often, and at 50% twice as often. Anything "
							   "under 50 ms counts as 50 ms.");
		timeHead->setToolTip("How each graph spreads time across its width. Default follows Scale default under "
							 "Time axis on the General tab.");
		verticalHead->setToolTip("How each graph turns values into height. Global default follows Scale default "
								 "under Vertical axis, on the General tab, where its tip describes each scale.");
		listGrid->addWidget(widthHead, 0, 2);
		listGrid->addWidget(sampleHead, 0, 3);
		listGrid->addWidget(timeHead, 0, 4);
		listGrid->addWidget(verticalHead, 0, 5);
		placeList();
		return list;
	}

	// puts each row's widgets on its grid line, in listRows' order
	void placeList() {
		for (size_t i = 0; i < listRows.size(); i++) {
			const int at = int(i) + 1;
			const auto cells = listRows[i].cells();
			const std::array<int, 8> cols = {0, 1, 2, 3, 4, 5, 7, 8};
			for (size_t k = 0; k < cells.size(); k++) {
				listGrid->removeWidget(cells[k]);
				// narrower graphs sit left, so the column is the widest's
				listGrid->addWidget(cells[k], at, cols[k], k == 1 ? Qt::AlignLeft | Qt::AlignVCenter : Qt::Alignment());
			}
		}
		// the next drag event reads the new places
		listGrid->activate();
		orderTabs();
	}

	// Tab goes the way the window reads, left to right and then down, with
	// each revert after its box: the search box, its results, the tab list,
	// the page, then the buttons. Qt's own order is the order things were
	// made in, and moving a widget in a layout leaves Tab where it was, so
	// this runs again after a move.
	void orderTabs() {
		if (!laidOut)
			return;
		std::vector<QWidget *> chain{search, results, tabList};
		stopsIn(pages, chain);
		std::ranges::copy(bottom, std::back_inserter(chain));
		for (size_t i = 1; i < chain.size(); i++)
			setTabOrder(chain[i - 1], chain[i]);
	}

	// Depth first through widgets and their layouts, with a grid read by
	// line and column, whatever order its parts were added in.
	static void stopsIn(QWidget *top, std::vector<QWidget *> &out) {
		// what's still to walk, the next one last
		std::vector<QObject *> left{top};
		while (!left.empty()) {
			QObject *next = left.back();
			left.pop_back();
			if (auto *l = qobject_cast<QLayout *>(next)) {
				auto *grid = qobject_cast<QGridLayout *>(l);
				std::vector<std::tuple<int, int, int>> at;
				for (int i = 0; i < l->count(); i++) {
					int line = 0;
					int col = 0;
					int lines = 0;
					int cols = 0;
					if (grid)
						grid->getItemPosition(i, &line, &col, &lines, &cols);
					at.emplace_back(line, col, i);
				}
				std::ranges::sort(at, std::greater());
				for (const auto &[line, col, i] : at) {
					QLayoutItem *it = l->itemAt(i);
					if (QWidget *w = it->widget())
						left.push_back(w);
					else if (QLayout *sub = it->layout())
						left.push_back(sub);
				}
				continue;
			}
			auto *w = qobject_cast<QWidget *>(next);
			if (!w || w->isWindow())
				continue;
			if ((w->focusPolicy() & Qt::TabFocus) && !w->focusProxy())
				out.push_back(w);
			if (auto *s = qobject_cast<QScrollArea *>(w))
				left.push_back(s->widget());
			// a number box's own line goes with it
			else if (!qobject_cast<QAbstractSpinBox *>(w) && !qobject_cast<QComboBox *>(w) && w->layout())
				left.push_back(w->layout());
		}
	}

	int listIndex(const std::string &name) const {
		for (size_t i = 0; i < listRows.size(); i++)
			if (listRows[i].name == name)
				return int(i);
		return -1;
	}

	void moveTo(int from, int to) {
		if (from < 0 || to < 0 || from == to || !move_graph(d, size_t(from), size_t(to)))
			return;
		refresh();
	}

	void moveBy(const std::string &name, int by) {
		const int from = listIndex(name);
		moveTo(from, std::clamp(from + by, 0, int(listRows.size()) - 1));
	}

	// `y` is in the list's own coordinates
	void dragTo(const std::string &name, int y) {
		int to = 0;
		for (size_t i = 1; i < listRows.size(); i++)
			if (y >= listGrid->cellRect(int(i) + 1, 0).top())
				to = int(i);
		moveTo(listIndex(name), to);
	}

	// after a drag, a revert or a reload of the order
	void refreshList() {
		std::vector<ListRow> sorted;
		for (auto &g : graph_rows(d)) {
			const int i = listIndex(std::string(g.name));
			if (i >= 0)
				sorted.push_back(listRows[size_t(i)]);
		}
		bool moved = sorted.size() != listRows.size();
		for (size_t i = 0; !moved && i < sorted.size(); i++)
			moved = sorted[i].name != listRows[i].name;
		if (moved) {
			listRows = sorted;
			placeList();
		}
		live_look(*live, d);
		for (auto &l : listRows) {
			l.space->fit();
			bool changed = false;
			for (Row *r : {l.show, l.width, l.sample, l.time, l.vertical})
				changed |= r->canReset;
			l.revert->setEnabled(changed);
			setTip(l.revert, changed ? "Back to the defaults." : "");
		}
	}

	QDoubleSpinBox *numberBox(Row &r) {
		auto *spin = new QDoubleSpinBox;
		spin->setDecimals(r.info.whole ? 0 : 2);
		spin->setRange(std::isfinite(r.info.min) ? r.info.min : -1e9, std::isfinite(r.info.max) ? r.info.max : 1e9);
		spin->setKeyboardTracking(false);
		connect(spin, &QDoubleSpinBox::valueChanged, this, [this, &r](double v) {
			set_number(d, r.id(), v);
			refresh();
		});
		// with keyboard tracking off, the box itself says nothing until it's left
		connect(spin->findChild<QLineEdit *>(), &QLineEdit::textEdited, this, [this] { updateApply(); });
		SelectOnClick::on(spin);
		wheel->guard(spin);
		return spin;
	}

	QWidget *buildControl(Row &r) {
		switch (r.info.control) {
		case ControlKind::Checkbox: {
			r.check = new QCheckBox;
			connect(r.check, &QCheckBox::toggled, this, [this, &r](bool on) {
				set_bool(d, r.id(), on);
				refresh();
			});
			return r.check;
		}
		case ControlKind::Slider: {
			r.slider = new TrackSlider;
			r.slider->setRange(0, SLIDER_STEPS);
			r.slider->setMinimumWidth(180);
			// as tall as the number box beside it, and the handle with it
			r.slider->setSizePolicy(QSizePolicy::Expanding, QSizePolicy::Preferred);
			connect(r.slider, &QSlider::valueChanged, this, [this, &r](int v) {
				set_slider(d, r.id(), double(v) / SLIDER_STEPS);
				refresh();
			});
			r.spin = numberBox(r);
			auto *w = new QWidget;
			auto *h = new QHBoxLayout(w);
			h->setContentsMargins(0, 0, 0, 0);
			h->addWidget(r.slider, 1);
			h->addWidget(r.spin);
			wheel->guard(r.slider);
			return w;
		}
		case ControlKind::Number: {
			r.spin = numberBox(r);
			return r.spin;
		}
		case ControlKind::Radio: {
			auto *w = new QWidget;
			auto *h = new QHBoxLayout(w);
			h->setContentsMargins(0, 0, 0, 0);
			auto *group = new QButtonGroup(w);
			for (size_t i = 0; i < r.info.options.size(); i++) {
				auto *b = new QRadioButton(qs(r.info.option_labels[i]));
				group->addButton(b);
				r.radios.push_back(b);
				r.keys.push_back(std::string(r.info.options[i]));
				connect(b, &QRadioButton::toggled, this, [this, &r, i](bool on) {
					// the button turned off fires too, and the one turned on handles it
					if (!on)
						return;
					set_text(d, r.id(), r.keys[i]);
					refresh();
				});
				h->addWidget(b);
			}
			h->addStretch(1); // NOLINT(clang-analyzer-cplusplus.NewDeleteLeaks): w is group's Qt parent
			return w;
		}
		case ControlKind::Dropdown: {
			r.combo = new SnugCombo;
			r.combo->setSizeAdjustPolicy(QComboBox::AdjustToContents);
			wheel->guard(r.combo);
			connect(r.combo, &QComboBox::activated, this, [this, &r](int i) {
				if (i >= 0 && size_t(i) < r.keys.size())
					set_text(d, r.id(), r.keys[size_t(i)]);
				refresh();
			});
			if (r.info.chooser)
				return themeButtons(r.combo);
			for (size_t i = 0; i < r.info.options.size(); i++) {
				r.combo->addItem(qs(r.info.option_labels[i]));
				r.keys.push_back(std::string(r.info.options[i]));
			}
			return r.combo;
		}
		// a heading is drawn by placeRow, and has no control
		case ControlKind::Heading:
		case ControlKind::Text:
		case ControlKind::File:
		case ControlKind::Color: break;
		}
		r.line = new QLineEdit;
		connect(r.line, &QLineEdit::editingFinished, this, [this, &r] {
			set_text(d, r.id(), r.line->text().toStdString());
			refresh();
		});
		connect(r.line, &QLineEdit::textEdited, this, [this] { updateApply(); });
		SelectOnClick::on(r.line);
		if (r.info.control != ControlKind::Color)
			return r.line;

		r.line->setValidator(new QRegularExpressionValidator(QRegularExpression("#?[0-9a-fA-F]{0,6}"), r.line));
		r.line->setMaximumWidth(r.line->fontMetrics().horizontalAdvance("#DDDDDDD") + 16);
		r.chip = new QPushButton;
		r.chip->setFixedSize(36, r.line->sizeHint().height());
		r.chip->setToolTip("Pick a color.");
		connect(r.chip, &QPushButton::clicked, this, [this, &r] { pickColor(r); });
		auto *w = new QWidget;
		auto *h = new QHBoxLayout(w);
		h->setContentsMargins(0, 0, 0, 0);
		h->addWidget(r.chip);
		h->addWidget(r.line);
		h->addStretch(1);
		return w;
	}

	// Like the rest of the window, these take effect at Apply.
	QWidget *themeButtons(QComboBox *combo) {
		saveTheme = new QPushButton("Save");
		auto *saveAs = new QPushButton("Save as...");
		renameTheme = new QPushButton("Rename...");
		deleteTheme = new QPushButton("Delete");
		auto *dice = new QPushButton("Randomize");
		saveTheme->setToolTip("Save the colors changed here into this theme.");
		saveAs->setToolTip("Save the colors shown here as a new theme of your own.");
		renameTheme->setToolTip("Give this theme another name.");
		deleteTheme->setToolTip("Delete this theme. Default is picked in its place.");
		dice->setToolTip("Pick random colors for every graph, in one scheme around the User color. Warning "
						 "colors, such as I/O wait, stay red and orange. The new colors are changes on top of "
						 "this theme, so Save as keeps them, and picking a theme drops them.");
		for (auto *b : {saveTheme, saveAs, renameTheme, deleteTheme, dice})
			b->setAutoDefault(false);
		connect(saveTheme, &QPushButton::clicked, this, [this] {
			save_theme(d);
			refresh();
		});
		connect(saveAs, &QPushButton::clicked, this, [this] { nameTheme("Save theme as", QString(), false); });
		connect(renameTheme, &QPushButton::clicked, this,
			[this] { nameTheme("Rename theme", qs(theme_name(d)), true); });
		connect(deleteTheme, &QPushButton::clicked, this, [this] {
			const QString name = qs(theme_name(d));
			if (!askDelete(name))
				return;
			delete_theme(d);
			refresh();
		});
		connect(dice, &QPushButton::clicked, this, [this] {
			randomize_theme(d);
			refresh();
		});
		auto *w = new QWidget;
		auto *h = new QHBoxLayout(w);
		h->setContentsMargins(0, 0, 0, 0);
		h->addWidget(combo);
		h->addSpacing(12);
		for (auto *b : {saveTheme, saveAs, renameTheme, deleteTheme, dice})
			h->addWidget(b);
		h->addStretch(1);
		return w;
	}

	// asks again after a name that won't do, with the reason
	void nameTheme(const QString &title, QString name, bool rename) {
		for (;;) {
			bool ok = false;
			name = QInputDialog::getText(this, title, "Name:", QLineEdit::Normal, name, &ok);
			if (!ok)
				return;
			const std::string typed = name.toStdString();
			auto err = rename ? rename_theme(d, typed) : save_theme_as(d, typed);
			if (err.empty())
				break;
			failed(rename ? "Theme wasn't renamed" : "Theme wasn't saved", qs(err), true);
		}
		refresh();
	}

	std::unique_ptr<ColorPicker> picker(Row &r) {
		if (!pick_open(d, r.id()))
			return nullptr;
		return std::make_unique<ColorPicker>(d, spokenName(r), [this] { refresh(); }, this);
	}

	void pickColor(Row &r) {
		if (auto pick = picker(r))
			pick->exec();
	}

	// an action rather than a setting, so it doesn't wait for Apply
	void resetHistory() {
		if (reset_deletes_saved(d) && !askReset())
			return;
		live_clear(*live);
		refresh();
		if (auto err = reset_history(d); !err.empty())
			failed("History wasn't reset", qs(err), false);
	}

	// a box still being typed in, which counts as a change before it's left
	bool typing() const {
		for (const auto &r : rows) {
			if (r->line && r->line->isModified())
				return true;
			if (r->spin && r->spin->text() != r->spin->textFromValue(r->spin->value()))
				return true;
		}
		return false;
	}

	void updateApply() {
		// the number boxes set their range before the button is made
		if (applyButton)
			applyButton->setEnabled(is_dirty(d) || typing());
	}

	// Alt+A clicks Apply with the focus left in the box, so nothing else
	// would take what was typed there.
	void takeTyped() {
		bool took = false;
		for (auto &r : rows) {
			if (r->line && r->line->isModified()) {
				r->line->setModified(false);
				set_text(d, r->id(), r->line->text().toStdString());
				took = true;
			}
			// a changed value refreshes through valueChanged
			if (r->spin)
				r->spin->interpretText();
		}
		if (took)
			refresh();
	}

	bool save() {
		takeTyped();
		if (!is_dirty(d))
			return true;
		auto err = apply(d);
		refresh();
		if (err.empty())
			return true;
		failed("Settings weren't saved", qs(err), true);
		return false;
	}

	// The title says what didn't happen, and `unchanged` adds the line that
	// says nothing did (style guide, Message boxes).
	void failed(const QString &title, const QString &why, bool unchanged) {
		showBox(this, QMessageBox::Warning, title, unchanged ? why + "\n\nNothing was changed." : why);
	}

	void refresh() {
		for (auto &rp : rows) {
			Row &r = *rp;
			if (r.head) {
				const bool shown = row_shown(d, r.info.id);
				r.head->setVisible(shown);
				r.rule->setVisible(shown);
				if (r.gap >= 0 && !(shown && r.sided))
					setMinHeight(r.grid, r.gap, shown ? HEAD_GAP : 0);
			}
			// the graph list's rows have a control and no label or revert
			if (!r.control)
				continue;
			auto st = row_state(d, r.info.id);
			r.canReset = st.can_reset;
			for (QWidget *w : {static_cast<QWidget *>(r.label), r.control, static_cast<QWidget *>(r.revert),
					 static_cast<QWidget *>(r.lineLabel)})
				if (w)
					w->setVisible(st.shown);
			// grayed while a switch above it is off, but its revert still works
			for (QWidget *w : {static_cast<QWidget *>(r.label), r.control, static_cast<QWidget *>(r.lineLabel)})
				if (w)
					w->setEnabled(st.counts);
			const QString tip = qs(st.tip);
			const QString text = qs(st.text);
			if (r.lineLabel)
				setTip(r.lineLabel, tip);
			if (r.label) {
				setTip(r.label, tip);
				r.revert->setEnabled(st.can_reset);
				setTip(r.revert, st.can_reset ? "Back to the default." : "");
			}
			if (r.check) {
				const QSignalBlocker b(r.check);
				r.check->setChecked(st.on);
				setTip(r.check, tip);
			}
			if (r.slider) {
				const QSignalBlocker b(r.slider);
				r.slider->setValue(int(std::lround(st.slider * SLIDER_STEPS)));
				setTip(r.slider, tip);
			}
			if (r.spin) {
				const QSignalBlocker b(r.spin);
				r.spin->setValue(st.number);
				setTip(r.spin, tip);
			}
			if (r.combo) {
				const QSignalBlocker b(r.combo);
				// only the theme chooser's options change, as themes are saved, and the rest were filled at build
				const auto &labels = r.info.chooser ? st.option_labels : r.info.option_labels;
				if (r.info.chooser) {
					std::vector<std::string> keys;
					for (auto &k : st.options)
						keys.push_back(std::string(k));
					if (keys != r.keys) {
						r.keys = keys;
						r.combo->clear();
						for (const auto &l : labels)
							r.combo->addItem(qs(l));
					}
				}
				for (size_t i = 0; i < r.keys.size(); i++) {
					const bool on = QString::fromStdString(r.keys[i]) == text;
					// a theme with changes on top says "Name *"
					r.combo->setItemText(int(i), on && !st.choice.empty() ? qs(st.choice) : qs(labels[i]));
					if (on)
						r.combo->setCurrentIndex(int(i));
				}
				setTip(r.combo, tip);
			}
			for (size_t i = 0; i < r.radios.size(); i++) {
				const QSignalBlocker b(r.radios[i]);
				r.radios[i]->setChecked(QString::fromStdString(r.keys[i]) == text);
				setTip(r.radios[i], tip);
			}
			if (r.line) {
				const QSignalBlocker b(r.line);
				r.line->setText(text);
				setTip(r.line, tip);
			}
			// a style sheet costs a restyle, and most refreshes change no color
			// fixed but for why it's grayed, which starts every tip in the row
			if (r.chip)
				setTip(r.chip, st.why.empty() ? QString("Pick a color.") : qs(st.why) + "\n\nPick a color.");
			if (r.chip && text != r.chipColor) {
				r.chipColor = text;
				r.chip->setStyleSheet(QString("background-color: %1; border: 1px solid palette(mid);").arg(text));
			}
		}
		if (list)
			refreshList();
		orderSections();
		lineUpSections();
		if (saveTheme) {
			auto b = theme_buttons(d);
			saveTheme->setEnabled(b.save);
			renameTheme->setEnabled(b.rename);
			deleteTheme->setEnabled(b.remove);
		}
		updateApply();
	}
};

// Properties on the panel item sends SIGUSR1 when this window is open
// already. The handler only writes a byte, and the event loop does the rest.
class Wake final {
public:
	explicit Wake(std::function<void()> act) {
		if (pipe2(fds.data(), O_CLOEXEC | O_NONBLOCK) != 0)
			return;
		writeEnd = fds[1];
		struct sigaction sa{};
		sa.sa_handler = onSignal;
		sigemptyset(&sa.sa_mask);
		sa.sa_flags = SA_RESTART;
		if (sigaction(SIGUSR1, &sa, &before) != 0) {
			writeEnd = -1;
			return;
		}
		caught = true;
		notifier = std::make_unique<QSocketNotifier>(fds[0], QSocketNotifier::Read);
		QObject::connect(notifier.get(), &QSocketNotifier::activated, [this, act = std::move(act)] {
			std::array<char, 16> drain{};
			while (read(fds[0], drain.data(), drain.size()) > 0) {
			}
			act();
		});
	}
	Wake(const Wake &) = delete;
	Wake &operator=(const Wake &) = delete;
	Wake(Wake &&) = delete;
	Wake &operator=(Wake &&) = delete;
	~Wake() {
		if (caught)
			sigaction(SIGUSR1, &before, nullptr);
		writeEnd = -1;
		notifier.reset();
		for (const int fd : fds)
			if (fd >= 0)
				close(fd);
	}

private:
	static void onSignal(int) {
		const int saved = errno;
		if (writeEnd >= 0)
			(void)!write(writeEnd, "w", 1);
		errno = saved;
	}
	// a signal handler can't safely touch anything else
	static inline volatile std::sig_atomic_t writeEnd =
		-1; // NOLINT(cppcoreguidelines-avoid-non-const-global-variables)
	std::array<int, 2> fds{-1, -1};
	struct sigaction before{};
	bool caught = false;
	std::unique_ptr<QSocketNotifier> notifier;
};

// The few libxcb calls askActive makes, as libxcb declares them. Qt's xcb
// plugin has the library loaded, so it's looked up rather than linked.
struct XcbCookie {
	unsigned int sequence;
};
struct XcbAtomReply {
	std::uint8_t responseType, pad;
	std::uint16_t sequence;
	std::uint32_t length, atom;
};
// data points at the first screen, whose first field is its root window
struct XcbScreens {
	const std::uint32_t *data;
	int rem, index;
};
struct XcbClientMessage {
	std::uint8_t responseType, format;
	std::uint16_t sequence;
	std::uint32_t window, type;
	std::array<std::uint32_t, 5> data;
};

// A window on another workspace is unmapped there, and Qt doesn't ask to
// activate a window it thinks is unmapped. So this asks as a pager would, and
// the window manager either switches to the window's workspace or brings the
// window over, depending on its settings. Does nothing on Wayland.
void askActive(QWidget &w) {
	auto *x11 = qApp->nativeInterface<QNativeInterface::QX11Application>();
	void *lib = x11 ? dlopen("libxcb.so.1", RTLD_LAZY | RTLD_NOLOAD) : nullptr;
	if (!lib)
		return;
	auto *intern = reinterpret_cast<XcbCookie (*)(void *, std::uint8_t, std::uint16_t, const char *)>(
		dlsym(lib, "xcb_intern_atom"));
	auto *reply = reinterpret_cast<XcbAtomReply *(*)(void *, XcbCookie, void **)>(dlsym(lib, "xcb_intern_atom_reply"));
	auto *setup = reinterpret_cast<const void *(*)(void *)>(dlsym(lib, "xcb_get_setup"));
	auto *screens = reinterpret_cast<XcbScreens (*)(const void *)>(dlsym(lib, "xcb_setup_roots_iterator"));
	auto *send = reinterpret_cast<XcbCookie (*)(void *, std::uint8_t, std::uint32_t, std::uint32_t, const char *)>(
		dlsym(lib, "xcb_send_event"));
	auto *flush = reinterpret_cast<int (*)(void *)>(dlsym(lib, "xcb_flush"));
	void *c = x11->connection();
	if (intern && reply && setup && screens && send && flush && c) {
		static constexpr std::string_view name = "_NET_ACTIVE_WINDOW";
		XcbAtomReply *atom = reply(c, intern(c, 0, std::uint16_t(name.size()), name.data()), nullptr);
		const XcbScreens roots = screens(setup(c));
		if (atom && roots.data) {
			XcbClientMessage ev{};
			ev.responseType = 33; // ClientMessage
			ev.format = 32;
			ev.window = std::uint32_t(w.winId());
			ev.type = atom->atom;
			ev.data[0] = 2; // from a pager, which focus-stealing guards let through
			// SubstructureNotify and SubstructureRedirect, as EWMH asks
			send(c, 0, *roots.data, (1U << 19) | (1U << 20), reinterpret_cast<const char *>(&ev));
			flush(c);
		}
		std::free(atom); // NOLINT(cppcoreguidelines-no-malloc): libxcb mallocs its replies
	}
	dlclose(lib);
}

// Not minimized, on top, and focused, with a picker or question that's open
// over it still on top of it.
void comeForward(QWidget &w) {
	w.setWindowState((w.windowState() & ~Qt::WindowMinimized) | Qt::WindowActive);
	w.raise();
	w.activateWindow();
	QWidget *top = QApplication::activeModalWidget();
	if (top && top != &w) {
		top->raise();
		top->activateWindow();
	}
	askActive(top ? *top : w);
}

// the handler that was in place before App, for while it starts
QtMessageHandler &qtSaidBefore() {
	static QtMessageHandler was = nullptr;
	return was;
}

// A platform that can't start, such as xcb with no display, is a qFatal,
// which aborts with a core dump. Qt's own lines say why, so pass them on and
// quit with 1, as for any other failure.
void quitOnFatal(QtMsgType type, const QMessageLogContext &where, const QString &text) {
	if (qtSaidBefore())
		qtSaidBefore()(type, where, text);
	else
		std::fputs(qPrintable(qFormatLogMessage(type, where, text) + '\n'), stderr);
	if (type == QtFatalMsg) {
		std::fflush(stderr);
		std::_Exit(1);
	}
}

// Qt reads argc and argv for as long as the app lives, and the platform
// before the app is made, so both come from a base built first.
struct AppArgs {
	explicit AppArgs(const QByteArray &platform) {
		if (!platform.isEmpty())
			qputenv("QT_QPA_PLATFORM", platform);
		qtSaidBefore() = qInstallMessageHandler(quitOnFatal);
	}
	int argc = 1;
	std::array<char, sizeof("tukzmon-settings")> name{"tukzmon-settings"};
	std::array<char *, 2> argv{name.data(), nullptr};
};

// One per call. The test hooks pass an offscreen platform. Only a platform
// that fails to start quits on its fatal message. A later one still aborts.
class App final : AppArgs, public QApplication {
public:
	explicit App(const QByteArray &platform = {}) : AppArgs(platform), QApplication(argc, argv.data()) {
		qInstallMessageHandler(qtSaidBefore());
	}
};

void openSized(Window &w) {
	// a page not shown yet keeps the size it had before its dropdowns were
	// filled, which squeezed the graph list
	for (auto *c : w.findChildren<QWidget *>())
		c->updateGeometry();
	// that only reaches each widget's own layout, and a row's line nested in it kept an old, narrower size, so General
	// opened too narrow and scrolled
	for (auto *l : w.findChildren<QLayout *>())
		l->invalidate();
	QSize size = w.sizeHint().expandedTo(QSize(560, 420));
	if (const QScreen *screen = w.screen())
		size = fitSize(size, screen->availableGeometry(), QMargins());
	w.resize(size);
}

// Cancel, Esc and the close button aren't failures, and the panel puts a
// nonzero exit in the item's tip.
int shownUntilClosed(Window &w) {
	w.exec();
	return 0;
}

void unreadable(const QString &text) { showBox(nullptr, QMessageBox::Critical, "Settings can't be read", text + "\n\nNothing was changed."); }

} // namespace

void say_unreadable(rust::Str text) {
	const App app;
	QApplication::setApplicationName("tukzmon-settings");
	unreadable(QString::fromUtf8(text.data(), int(text.size())));
}

std::int32_t run_dialog(Dialog &d, rust::Str snapshot) {
	App app;
	QApplication::setApplicationName("tukzmon-settings");
	TipWrap tipWrap;
	app.installEventFilter(&tipWrap);
	tukzmon::App::setStyle(new BoxStyle);
	Window w(d);
	openSized(w);
	if (snapshot.empty()) {
		const Wake wake([&w] { comeForward(w); });
		return shownUntilClosed(w);
	}

	// one picture per tab with rows, as base-1.png, base-2.png, and so on, then
	// the color picker
	QString base = QString::fromUtf8(snapshot.data(), int(snapshot.size()));
	if (base.endsWith(".png"))
		base.chop(4);
	w.show();
	int n = 0;
	for (int i = 0; i < w.tabCount(); i++) {
		if (!w.isLeaf(i))
			continue;
		w.select(i);
		tukzmon::App::processEvents();
		if (!w.grab().save(QString("%1-%2.png").arg(base).arg(++n)))
			return 3;
	}
	if (auto pick = w.firstPicker()) {
		pick->show();
		tukzmon::App::processEvents();
		const bool saved = pick->grab().save(QString("%1-%2.png").arg(base).arg(++n));
		pick->reject();
		if (!saved)
			return 3;
	}
	return 0;
}

rust::Vec<rust::String> greyed_rows(Dialog &d) {
	const App app("offscreen");
	const Window w(d);
	rust::Vec<rust::String> ids;
	for (auto &id : w.greyed())
		ids.push_back(rust::String(id));
	return ids;
}

rust::Vec<rust::String> greyed_tips_without_why(Dialog &d) {
	const App app("offscreen");
	const Window w(d);
	rust::Vec<rust::String> out;
	for (auto &line : w.greyedTipsWithoutWhy())
		out.push_back(rust::String(line));
	return out;
}

rust::Vec<std::int32_t> graph_list_places(Dialog &d) {
	const App app("offscreen");
	Window w(d);
	w.show();
	tukzmon::App::processEvents();
	rust::Vec<std::int32_t> out;
	for (const int v : w.listPlaces())
		out.push_back(v);
	return out;
}

namespace {
TabShown shownNow(Window &w, const std::string &label) {
	TabShown t;
	t.label = rust::String(label);
	for (auto &id : w.shownRows())
		t.rows.push_back(rust::String(id));
	for (auto &line : w.dimLines())
		t.dim.push_back(rust::String(line));
	return t;
}

void eachTab(Window &w, rust::Vec<TabShown> &out) {
	for (int i = 0; i < w.tabCount(); i++) {
		w.select(i);
		QApplication::processEvents();
		out.push_back(shownNow(w, w.tabText(i)));
	}
}
} // namespace

rust::Vec<TabShown> tabs_shown(Dialog &d) {
	const App app("offscreen");
	Window w(d);
	w.show();
	rust::Vec<TabShown> out;
	eachTab(w, out);
	return out;
}

rust::Vec<TabShown> tabs_after_move(Dialog &d, rust::Str pick, std::size_t from, std::size_t to) {
	const App app("offscreen");
	Window w(d);
	w.show();
	const QString want = QString::fromUtf8(pick.data(), int(pick.size()));
	for (int i = 0; i < w.tabCount(); i++)
		if (QString::fromStdString(w.tabText(i)).trimmed() == want)
			w.select(i);
	tukzmon::App::processEvents();
	w.moveGraph(int(from), int(to));
	tukzmon::App::processEvents();
	rust::Vec<TabShown> out;
	out.push_back(shownNow(w, w.selectedText()));
	eachTab(w, out);
	return out;
}

rust::Vec<rust::String> sections_after_move(Dialog &d, std::size_t from, std::size_t to) {
	const App app("offscreen");
	Window w(d);
	w.show();
	for (int i = 0; i < w.tabCount(); i++)
		if (QString::fromStdString(w.tabText(i)).trimmed() == "Colors")
			w.select(i);
	tukzmon::App::processEvents();
	w.moveGraph(int(from), int(to));
	tukzmon::App::processEvents();
	rust::Vec<rust::String> out;
	for (auto &s : w.sectionPlaces())
		out.push_back(rust::String(s));
	return out;
}

rust::Vec<rust::String> tabs_by_key(Dialog &d, bool back, bool fromPage, bool pageKeys) {
	const App app("offscreen");
	Window w(d);
	w.show();
	w.activateWindow();
	tukzmon::App::processEvents();
	if (fromPage)
		if (QWidget *box = w.firstBox(true))
			box->setFocus();
	rust::Vec<rust::String> out;
	for (int i = 0; i < w.tabCount(); i++) {
		out.push_back(rust::String(QString::fromStdString(w.selectedText()).trimmed().toStdString()));
		QWidget *to = QApplication::focusWidget() ? QApplication::focusWidget() : &w;
		int key = back ? Qt::Key_Backtab : Qt::Key_Tab;
		if (pageKeys)
			key = back ? Qt::Key_PageUp : Qt::Key_PageDown;
		QKeyEvent down(QEvent::KeyPress, key,
			back && !pageKeys ? Qt::ControlModifier | Qt::ShiftModifier : Qt::ControlModifier);
		// Qt runs app filters only on the thread that made the first
		// QApplication, and each test has a thread of its own
		if (!w.eventFilter(to, &down))
			QApplication::sendEvent(to, &down);
		tukzmon::App::processEvents();
	}
	return out;
}

rust::Vec<TabShown> tabs_picked(Dialog &d, rust::Str picks) {
	const App app("offscreen");
	Window w(d);
	w.show();
	rust::Vec<TabShown> out;
	for (const QString &want : QString::fromUtf8(picks.data(), int(picks.size())).split(',')) {
		for (int i = 0; i < w.tabCount(); i++)
			if (QString::fromStdString(w.tabText(i)).trimmed() == want)
				w.select(i);
		tukzmon::App::processEvents();
		out.push_back(shownNow(w, w.selectedText()));
	}
	return out;
}

rust::Vec<rust::String> search_steps(Dialog &d) {
	const App app("offscreen");
	Window w(d);
	openSized(w);
	w.show();
	w.activateWindow();
	tukzmon::App::processEvents();
	const QSize size = w.size();
	rust::Vec<rust::String> out;
	auto say = [&out](const QString &line) { out.push_back(rust::String(line.toStdString())); };
	auto focus = [] {
		const QWidget *f = QApplication::focusWidget();
		return f ? QString(f->metaObject()->className()) + "|" + f->accessibleName() : QString("none");
	};
	// the app filter runs only on the first QApplication's thread, as in tabs_by_key
	auto key = [&w](int k, Qt::KeyboardModifiers mods = Qt::NoModifier, const QString &text = QString()) {
		QWidget *to = QApplication::focusWidget() ? QApplication::focusWidget() : &w;
		QKeyEvent down(QEvent::KeyPress, k, mods, text);
		if (!w.eventFilter(to, &down))
			QApplication::sendEvent(to, &down);
		QKeyEvent up(QEvent::KeyRelease, k, mods, text);
		QApplication::sendEvent(to, &up);
		tukzmon::App::processEvents();
	};
	auto type = [&](const QString &text) {
		w.searchBox()->selectAll();
		key(Qt::Key_Backspace);
		for (const QChar c : text)
			key(c == ' ' ? int(Qt::Key_Space) : int(c.toUpper().unicode()), Qt::NoModifier, QString(c));
	};
	auto state = [&] {
		const QListWidget *l = w.resultList();
		return QString("results %1 row %2 first %3 nomatch %4 size %5")
			.arg(w.searching() ? l->count() : -1)
			.arg(l->currentRow())
			.arg(l->count() > 0 ? l->item(0)->text() : QString())
			.arg(int(w.noMatchShown()))
			.arg(w.size() == size ? "same" : "changed");
	};
	// where search went: the tab picked, the focus, whether it's in view,
	// lit, and the box after
	auto went = [&] {
		const QWidget *f = QApplication::focusWidget();
		bool inView = false;
		for (const QWidget *p = f; p && !inView; p = p->parentWidget())
			if (const auto *s = qobject_cast<const QScrollArea *>(p)) {
				const QRect at(f->mapTo(s->viewport(), QPoint()), f->size());
				inView = s->viewport()->rect().contains(at);
			}
		return QString("tab %1 focus %2 seen %3 lit %4 box '%5' searching %6 size %7")
			.arg(QString::fromStdString(w.selectedText()).trimmed(), focus())
			.arg(int(inView))
			.arg(int(w.flashOver(f)))
			.arg(w.searchBox()->text())
			.arg(int(w.searching()))
			.arg(w.size() == size ? "same" : "changed");
	};
	say("open " + focus());
	if (QWidget *box = w.firstBox(true))
		box->setFocus();
	key(Qt::Key_F, Qt::ControlModifier);
	say("ctrl+f " + focus());
	type("border");
	say(state());
	w.resultList()->setFocus();
	key(Qt::Key_F, Qt::ControlModifier);
	say("again " + focus() + " picked '" + w.searchBox()->selectedText() + "'");
	key(Qt::Key_Down);
	key(Qt::Key_Down);
	say("down " + state());
	key(Qt::Key_Up);
	say("up " + state());
	type("plugged in");
	say(state());
	key(Qt::Key_Return);
	say("enter " + went());
	QElapsedTimer t;
	t.start();
	while (w.flashing() && t.elapsed() < FLASH_MS + 2000)
		tukzmon::App::processEvents(QEventLoop::AllEvents, 50);
	say(QString("faded %1 after %2").arg(int(!w.flashing())).arg(t.elapsed() >= FLASH_MS - 100 ? "long" : "short"));
	w.searchBox()->setFocus();
	type("keep across");
	QListWidget *l = w.resultList();
	if (l->count() > 0) {
		const QPoint at = l->visualItemRect(l->item(0)).center();
		for (const auto kind : {QEvent::MouseButtonPress, QEvent::MouseButtonRelease}) {
			QMouseEvent e(kind, QPointF(at), QPointF(l->viewport()->mapToGlobal(at)), Qt::LeftButton,
				kind == QEvent::MouseButtonPress ? Qt::LeftButton : Qt::NoButton, Qt::NoModifier);
			QApplication::sendEvent(l->viewport(), &e);
		}
		tukzmon::App::processEvents();
	}
	say("click " + went());
	w.searchBox()->setFocus();
	type("cpu");
	w.select(1);
	tukzmon::App::processEvents();
	say("picked " + went());
	w.searchBox()->setFocus();
	type("zzqqxx");
	say(state());
	key(Qt::Key_Escape);
	say(QString("esc box '%1' searching %2 open %3 focus %4")
			.arg(w.searchBox()->text())
			.arg(int(w.searching()))
			.arg(int(w.isVisible()))
			.arg(focus()));
	key(Qt::Key_Escape);
	say(QString("esc open %1 %2").arg(int(w.isVisible())).arg(w.result() == QDialog::Rejected ? "cancel" : "ok"));
	return out;
}

rust::Vec<rust::String> section_tops(Dialog &d) {
	const App app("offscreen");
	Window w(d);
	w.show();
	for (int i = 0; i < w.tabCount(); i++)
		if (QString::fromStdString(w.tabText(i)).trimmed() == "Colors")
			w.select(i);
	tukzmon::App::processEvents();
	rust::Vec<rust::String> out;
	for (auto &s : w.sectionTops())
		out.push_back(rust::String(s));
	return out;
}

rust::Vec<rust::String> row_spots(Dialog &d) {
	const App app("offscreen");
	Window w(d);
	openSized(w);
	w.show();
	tukzmon::App::processEvents();
	rust::Vec<rust::String> out;
	for (auto &s : w.rowSpots())
		out.push_back(rust::String(s));
	return out;
}

rust::Vec<rust::String> colors_row_spots(Dialog &d) { return tab_row_spots(d, "Colors"); }

rust::Vec<rust::String> tab_row_spots(Dialog &d, rust::Str tab) {
	const App app("offscreen");
	Window w(d);
	openSized(w);
	w.show();
	const QString want = QString::fromUtf8(tab.data(), int(tab.size()));
	for (int i = 0; i < w.tabCount(); i++)
		if (QString::fromStdString(w.tabText(i)).trimmed() == want)
			w.select(i);
	tukzmon::App::processEvents();
	rust::Vec<rust::String> out;
	for (auto &s : w.rowSpots())
		out.push_back(rust::String(s));
	return out;
}

rust::Vec<rust::String> list_cells(Dialog &d) {
	const App app("offscreen");
	Window w(d);
	openSized(w);
	w.show();
	for (int i = 0; i < w.tabCount(); i++)
		if (QString::fromStdString(w.tabText(i)).trimmed() == "Graphs")
			w.select(i);
	tukzmon::App::processEvents();
	rust::Vec<rust::String> out;
	for (auto &s : w.listCells())
		out.push_back(rust::String(s));
	return out;
}

rust::Vec<rust::String> bottom_buttons(Dialog &d) {
	const App app("offscreen");
	const Window w(d);
	rust::Vec<rust::String> out;
	for (auto &t : w.buttonTexts())
		out.push_back(rust::String(t));
	return out;
}

rust::Vec<rust::String> enter_on(Dialog &d, rust::Str button) {
	const App app("offscreen");
	Window w(d);
	w.show();
	w.activateWindow();
	tukzmon::App::processEvents();
	QString name = QString::fromUtf8(button.data(), int(button.size()));
	std::unique_ptr<ColorPicker> pick;
	QDialog *top = &w;
	if (name.startsWith("picker ")) {
		pick = w.firstPicker();
		if (!pick)
			return {};
		pick->show();
		top = pick.get();
		name.remove(0, 7);
	}
	QWidget *to = nullptr;
	int clicks = 0;
	auto find = [&] {
		for (auto *b : top->findChildren<QPushButton *>())
			if (QString(b->text()).remove(QChar('&')) == name && b->isVisible()) {
				QObject::connect(b, &QPushButton::clicked, &w, [&clicks] { clicks++; });
				to = b;
				return;
			}
	};
	if (pick) {
		tukzmon::App::processEvents();
		find();
	}
	for (int i = 0; i < w.tabCount() && !to && !pick; i++) {
		w.select(i);
		tukzmon::App::processEvents();
		if (name.isEmpty())
			to = w.firstBox(true);
		else
			find();
	}
	if (!to)
		return {};
	to->setFocus();
	QKeyEvent down(QEvent::KeyPress, Qt::Key_Return, Qt::NoModifier);
	// the app filter runs only on the first QApplication's thread, as in tabs_by_key
	if (!w.eventFilter(to, &down))
		QApplication::sendEvent(to, &down);
	tukzmon::App::processEvents();
	const char *closed = top->result() == QDialog::Accepted ? "ok" : "cancel";
	rust::Vec<rust::String> out;
	out.push_back(rust::String(std::to_string(clicks)));
	out.push_back(rust::String(top->isVisible() ? "open" : closed));
	return out;
}

rust::Vec<rust::String> footer_keys(Dialog &d) {
	const App app("offscreen");
	rust::Vec<rust::String> out;
	{
		Window w(d);
		auto pick = w.firstPicker();
		for (QWidget *top : std::initializer_list<QWidget *>{&w, pick.get()}) {
			if (!top)
				continue;
			for (QWidget *c : top->findChildren<QWidget *>()) {
				// the picker is the window's child
				if (c->window() != top)
					continue;
				QString text;
				if (auto *b = qobject_cast<QAbstractButton *>(c))
					text = b->text();
				else if (auto *l = qobject_cast<QLabel *>(c); l && l->buddy())
					text = l->text();
				const QKeySequence key = QKeySequence::mnemonic(text);
				if (!key.isEmpty())
					out.push_back(rust::String(QString("%1 %2 %3")
							.arg(top == &w ? "window" : "picker", key.toString(), text.remove('&'))
							.toStdString()));
			}
		}
		if (pick)
			pick->reject();
	}
	for (const auto &[key, name] : {std::pair{Qt::Key_A, "A"}, std::pair{Qt::Key_C, "C"}, std::pair{Qt::Key_O, "O"}}) {
		Window w(d);
		w.show();
		w.activateWindow();
		tukzmon::App::processEvents();
		if (QWidget *box = w.firstBox(true))
			box->setFocus();
		tukzmon::App::processEvents();
		QStringList clicked;
		for (auto *b : w.findChildren<QPushButton *>())
			QObject::connect(b, &QPushButton::clicked, &w,
				[&clicked, b] { clicked << QString(b->text()).remove('&'); });
		QWidget *to = QApplication::focusWidget() ? QApplication::focusWidget() : &w;
		const QString typed = QString(name).toLower();
		QKeyEvent down(QEvent::KeyPress, key, Qt::AltModifier, typed);
		QKeyEvent up(QEvent::KeyRelease, key, Qt::AltModifier, typed);
		QApplication::sendEvent(to, &down);
		QApplication::sendEvent(to, &up);
		// a mnemonic clicks the way animateClick does, after a moment
		QElapsedTimer t;
		t.start();
		while (clicked.isEmpty() && t.elapsed() < 1000)
			tukzmon::App::processEvents(QEventLoop::AllEvents, 20);
		const char *closed = w.result() == QDialog::Accepted ? "ok" : "cancel";
		out.push_back(rust::String(
			QString("Alt+%1 %2 %3").arg(name, clicked.join(","), w.isVisible() ? "open" : closed).toStdString()));
	}
	return out;
}

rust::Vec<rust::String> list_head_tips(Dialog &d) {
	const App app("offscreen");
	const Window w(d);
	rust::Vec<rust::String> out;
	for (const char *head : {"Width %", "Sample %", "Time axis", "Vertical scale"})
		for (auto *l : w.findChildren<QLabel *>())
			// General's Time axis heading is bold, and isn't the list's
			if (l->text() == head && !l->font().bold())
				out.push_back(rust::String(std::string(head) + ": " + l->toolTip().toStdString()));
	return out;
}

namespace {
void press(QWidget *w, int key, const QString &text = QString()) {
	QKeyEvent down(QEvent::KeyPress, key, Qt::NoModifier, text);
	QKeyEvent up(QEvent::KeyRelease, key, Qt::NoModifier, text);
	QApplication::sendEvent(w, &down);
	QApplication::sendEvent(w, &up);
}
} // namespace

rust::Vec<bool> apply_while_typing(Dialog &d, bool number) {
	const App app("offscreen");
	Window w(d);
	QWidget *box = w.firstBox(number);
	if (!box)
		return {};
	rust::Vec<bool> out;
	out.push_back(w.applyOn());
	// the last digit typed over with another, which stays in range
	auto *spin = qobject_cast<QDoubleSpinBox *>(box);
	const QString text = spin ? spin->text() : static_cast<QLineEdit *>(box)->text();
	const QChar digit = text.back() == '1' ? '2' : '1';
	press(box, Qt::Key_End);
	press(box, Qt::Key_Backspace);
	press(box, digit == '1' ? Qt::Key_1 : Qt::Key_2, digit);
	out.push_back(w.applyOn());
	w.commitTyped();
	out.push_back(is_dirty(d));
	return out;
}

rust::Vec<bool> teardown_while_typing(Dialog &d) {
	const App app("offscreen");
	auto w = std::make_unique<Window>(d);
	w->show();
	w->activateWindow();
	QWidget *box = w->firstBox(false);
	for (int i = 0; box && !box->isVisible() && i < w->tabCount(); i++) {
		w->select(i);
		tukzmon::App::processEvents();
	}
	if (!box || !box->isVisible())
		return {};
	box->setFocus();
	tukzmon::App::processEvents();
	press(box, Qt::Key_End);
	press(box, Qt::Key_Backspace);
	rust::Vec<bool> out;
	out.push_back(box->hasFocus());
	out.push_back(w->applyOn());
	w.reset();
	out.push_back(is_dirty(d));
	return out;
}

rust::Vec<rust::String> click_selects(Dialog &d) {
	const App app("offscreen");
	Window w(d);
	openSized(w);
	w.show();
	w.activateWindow();
	tukzmon::App::processEvents();
	rust::Vec<rust::String> out;
	const std::vector<std::pair<const char *, QWidget *>> fields{{"search", w.searchBox()},
		{"number", w.firstBox(true)}, {"color", w.firstBox(false)}};
	for (const auto &f : fields) {
		const char *name = f.first;
		QWidget *field = f.second;
		for (int i = 0; field && !field->isVisible() && i < w.tabCount(); i++) {
			w.select(i);
			tukzmon::App::processEvents();
		}
		auto *edit = field ? qobject_cast<QLineEdit *>(field) : nullptr;
		if (field && !edit)
			edit = field->findChild<QLineEdit *>();
		if (!edit || !field->isVisible())
			continue;
		auto mouse = [edit](QEvent::Type type, QPoint at, Qt::MouseButtons held) {
			QMouseEvent e(type, QPointF(at), QPointF(edit->mapToGlobal(at)), Qt::LeftButton, held, Qt::NoModifier);
			QApplication::sendEvent(edit, &e);
		};
		// as a press does it, before the line edit has the press
		auto enter = [&w, field] {
			w.pageList()->setFocus(Qt::OtherFocusReason);
			tukzmon::App::processEvents();
			field->setFocus(Qt::MouseFocusReason);
		};
		auto all = [edit] {
			tukzmon::App::processEvents();
			return int(edit->hasSelectedText() && edit->selectedText() == edit->text());
		};
		if (edit->text().size() < 3)
			edit->setText(edit->text() + "123");
		const QPoint mid = edit->rect().center();
		enter();
		mouse(QEvent::MouseButtonPress, mid, Qt::LeftButton);
		mouse(QEvent::MouseButtonRelease, mid, Qt::NoButton);
		const int click = all();
		mouse(QEvent::MouseButtonPress, mid, Qt::LeftButton);
		mouse(QEvent::MouseButtonRelease, mid, Qt::NoButton);
		tukzmon::App::processEvents();
		const int again = int(edit->hasSelectedText());
		enter();
		// over the first letter only
		QPoint start(edit->rect().left() + 2, mid.y());
		while (start.x() < edit->width() && edit->cursorPositionAt(start) < 0)
			start.rx()++;
		QPoint stop = start;
		while (stop.x() < edit->width() && edit->cursorPositionAt(stop) < 1)
			stop.rx()++;
		stop.rx() += 2;
		mouse(QEvent::MouseButtonPress, start, Qt::LeftButton);
		mouse(QEvent::MouseMove, stop, Qt::LeftButton);
		mouse(QEvent::MouseButtonRelease, stop, Qt::NoButton);
		const int drag = all();
		out.push_back(rust::String(QString("%1 click %2 again %3 drag %4 kept %5")
				.arg(name)
				.arg(click)
				.arg(again)
				.arg(drag)
				.arg(int(edit->hasSelectedText()))
				.toStdString()));
		w.searchBox()->clear();
	}
	return out;
}

// A press that focuses a field off its text, on a spin arrow or the clear
// button, then a click in the text, which places the caret.
rust::Vec<rust::String> click_aside_selects(Dialog &d) {
	const App app("offscreen");
	Window w(d);
	openSized(w);
	w.show();
	w.activateWindow();
	tukzmon::App::processEvents();
	rust::Vec<rust::String> out;
	const std::vector<std::pair<const char *, QWidget *>> fields{{"search", w.searchBox()}, {"number", w.firstBox(true)}};
	for (const auto &[name, field] : fields) {
		for (int i = 0; field && !field->isVisible() && i < w.tabCount(); i++) {
			w.select(i);
			tukzmon::App::processEvents();
		}
		auto *edit = field ? qobject_cast<QLineEdit *>(field) : nullptr;
		if (field && !edit)
			edit = field->findChild<QLineEdit *>();
		if (!edit || !field->isVisible())
			continue;
		auto mouse = [](QWidget *to, QEvent::Type type, QPoint at, Qt::MouseButtons held) {
			QMouseEvent e(type, QPointF(at), QPointF(to->mapToGlobal(at)), Qt::LeftButton, held, Qt::NoModifier);
			QApplication::sendEvent(to, &e);
		};
		auto click = [&mouse](QWidget *to, QPoint at) {
			mouse(to, QEvent::MouseButtonPress, at, Qt::LeftButton);
			mouse(to, QEvent::MouseButtonRelease, at, Qt::NoButton);
		};
		QString aside = "none";
		if (edit->text().size() < 3)
			edit->setText(edit->text() + "123");
		w.pageList()->setFocus(Qt::OtherFocusReason);
		tukzmon::App::processEvents();
		// as a press does it, before the press itself
		field->setFocus(Qt::MouseFocusReason);
		if (auto *spin = qobject_cast<QAbstractSpinBox *>(field)) {
			QStyleOptionSpinBox opt;
			opt.initFrom(spin);
			opt.subControls = QStyle::SC_All;
			opt.buttonSymbols = spin->buttonSymbols();
			opt.frame = spin->hasFrame();
			opt.stepEnabled = QAbstractSpinBox::StepUpEnabled | QAbstractSpinBox::StepDownEnabled;
			auto *dbl = qobject_cast<QDoubleSpinBox *>(spin);
			const bool atTop = dbl && dbl->value() >= dbl->maximum();
			const QRect arrow = spin->style()->subControlRect(QStyle::CC_SpinBox, &opt, atTop ? QStyle::SC_SpinBoxDown : QStyle::SC_SpinBoxUp, spin);
			const QString was = spin->text();
			click(spin, arrow.center());
			aside = spin->text() != was ? "stepped" : "missed";
		} else if (auto *clear = edit->findChild<QToolButton *>(); clear && clear->isVisible()) {
			click(clear, clear->rect().center());
			aside = edit->text().isEmpty() ? "cleared" : "missed";
			tukzmon::App::processEvents();
			for (const char c : {'c', 'p', 'u'})
				press(edit, Qt::Key_A + (c - 'a'), QString(c));
		}
		tukzmon::App::processEvents();
		click(edit, edit->rect().center());
		tukzmon::App::processEvents();
		const bool all = edit->hasSelectedText() && edit->selectedText() == edit->text();
		out.push_back(rust::String(QString("%1 %2 all %3").arg(name, aside).arg(int(all)).toStdString()));
		w.searchBox()->clear();
	}
	return out;
}

rust::Vec<rust::String> control_names(Dialog &d) {
	const App app("offscreen");
	Window w(d);
	rust::Vec<rust::String> out;
	for (QWidget *c : w.findChildren<QWidget *>()) {
		if (!(c->focusPolicy() & Qt::TabFocus))
			continue;
		// a box's own line edit is the box
		bool inner = false;
		for (QWidget *up = c->parentWidget(); up && up != &w; up = up->parentWidget())
			inner |= qobject_cast<QAbstractSpinBox *>(up) || qobject_cast<QComboBox *>(up);
		if (inner)
			continue;
		const QAccessibleInterface *a = QAccessible::queryAccessibleInterface(c);
		QString line = QString(c->metaObject()->className()) + "|";
		if (a) {
			line += a->text(QAccessible::Name);
			for (const auto &[by, how] : a->relations(QAccessible::Label))
				line += "|" + by->text(QAccessible::Name);
		}
		out.push_back(rust::String(line.toStdString()));
	}
	if (auto pick = w.firstPicker()) {
		out.push_back(rust::String("title|" + pick->windowTitle().toStdString()));
		pick->reject();
	}
	return out;
}

namespace {
// close to the dark themes where the empty checkbox went missing
QPalette testPalette(bool dark) {
	QPalette pal = QApplication::palette();
	if (dark) {
		pal.setColor(QPalette::Window, QColor("#2b2b2b"));
		pal.setColor(QPalette::WindowText, QColor("#dcdcdc"));
		pal.setColor(QPalette::Base, QColor("#2f2f2f"));
		pal.setColor(QPalette::Text, QColor("#dcdcdc"));
		pal.setColor(QPalette::Button, QColor("#353535"));
	}
	return pal;
}
} // namespace

rust::Vec<rust::String> page_shades(Dialog &d, bool dark) {
	const App app("offscreen");
	tukzmon::App::setStyle(new BoxStyle);
	const QPalette pal = testPalette(dark);
	tukzmon::App::setPalette(pal);
	Window w(d);
	w.resize(w.sizeHint().expandedTo(QSize(560, 420)));
	w.show();
	rust::Vec<rust::String> out;
	out.push_back(rust::String(pal.color(QPalette::Window).name().toStdString()));
	for (int i = 0; i < w.tabCount(); i++) {
		w.select(i);
		tukzmon::App::processEvents();
		const auto [in, tabs, rest] = w.shadesNow();
		out.push_back(rust::String(QString::fromStdString(w.tabText(i)).trimmed().toStdString() + " " +
			in.name().toStdString() + " " + tabs.name().toStdString() + " " + rest.name().toStdString()));
	}
	return out;
}

rust::Vec<std::int32_t> chip_restyles(Dialog &d, rust::Str color) {
	const App app("offscreen");
	Window w(d);
	rust::Vec<std::int32_t> out;
	for (const int n : w.chipRestyles(std::string(color)))
		out.push_back(n);
	return out;
}

rust::Vec<std::int32_t> refresh_churn(Dialog &d, rust::Str id, double number) {
	const App app("offscreen");
	Window w(d);
	w.show();
	tukzmon::App::processEvents();
	rust::Vec<std::int32_t> out;
	for (const int n : w.refreshChurn(std::string(id), number))
		out.push_back(n);
	return out;
}

rust::Vec<double> refresh_micros(Dialog &d, std::size_t times) {
	const App app("offscreen");
	Window w(d);
	w.show();
	tukzmon::App::processEvents();
	rust::Vec<double> out;
	for (const double v : w.refreshTimes(int(times)))
		out.push_back(v);
	return out;
}

double empty_box_contrast(bool dark) {
	const App app("offscreen");
	tukzmon::App::setStyle(new BoxStyle);
	const QPalette pal = testPalette(dark);
	tukzmon::App::setPalette(pal);
	QCheckBox box;
	const QImage img = box.grab().toImage();
	auto lum = [](QColor c) {
		auto lin = [](double v) { return v <= 0.04045 ? v / 12.92 : std::pow((v + 0.055) / 1.055, 2.4); };
		return (0.2126 * lin(c.redF())) + (0.7152 * lin(c.greenF())) + (0.0722 * lin(c.blueF()));
	};
	const double back = lum(pal.color(QPalette::Window));
	double best = 1;
	for (int y = 0; y < img.height(); y++)
		for (int x = 0; x < img.width(); x++) {
			const double l = lum(img.pixelColor(x, y));
			best = std::max(best, (std::max(l, back) + 0.05) / (std::min(l, back) + 0.05));
		}
	return best;
}

rust::Vec<std::int32_t> slider_accent_pixels() {
	const App app("offscreen");
	tukzmon::App::setStyle(new BoxStyle);
	// as the GTK theme gives it, with the same accent when disabled
	QPalette pal = QApplication::palette();
	const QColor accent("#3584e4");
	for (auto group : {QPalette::Active, QPalette::Inactive, QPalette::Disabled})
		pal.setColor(group, QPalette::Highlight, accent);
	tukzmon::App::setPalette(pal);
	rust::Vec<std::int32_t> out;
	for (const bool on : {true, false}) {
		TrackSlider s;
		s.setRange(0, SLIDER_STEPS);
		s.setValue(SLIDER_STEPS / 2);
		s.resize(200, 24);
		s.setEnabled(on);
		const QImage img = s.grab().toImage();
		std::int32_t n = 0;
		for (int y = 0; y < img.height(); y++)
			for (int x = 0; x < img.width(); x++) {
				const QColor c = img.pixelColor(x, y);
				// blue well over red and green, as only the accent is here
				if (c.blue() - std::max(c.red(), c.green()) > 60)
					n++;
			}
		out.push_back(n);
	}
	return out;
}

rust::Vec<rust::String> button_gaps(Dialog &d) {
	const App app("offscreen");
	tukzmon::App::setStyle(new BoxStyle);
	Window w(d);
	QMessageBox box(QMessageBox::Question, "Reset history", "Reset history?", QMessageBox::Yes | QMessageBox::No);
	rust::Vec<rust::String> out;
	auto *style = tukzmon::App::style();
	for (QWidget *top : std::initializer_list<QWidget *>{&w, &box}) {
		top->show();
		tukzmon::App::processEvents();
		for (auto *b : top->findChildren<QPushButton *>()) {
			if (b->text().isEmpty())
				continue;
			QStyleOptionButton opt;
			opt.initFrom(b);
			opt.text = b->text();
			if (b->autoDefault())
				opt.features |= QStyleOptionButton::AutoDefaultButton;
			const QRect inner = style->subElementRect(QStyle::SE_PushButtonContents, &opt, b);
			const QSize text = b->fontMetrics().size(Qt::TextShowMnemonic, b->text());
			out.push_back(
				rust::String(b->text().toStdString() + " " + std::to_string((inner.width() - text.width()) / 2) + " " +
					std::to_string((inner.height() - text.height()) / 2)));
		}
	}
	return out;
}

rust::Vec<rust::String> button_heights(Dialog &d) {
	const App app("offscreen");
	tukzmon::App::setStyle(new BoxStyle);
	Window w(d);
	openSized(w);
	w.show();
	rust::Vec<rust::String> out;
	std::vector<const QPushButton *> seen;
	auto take = [&](const QWidget &top) {
		for (auto *b : top.findChildren<QPushButton *>()) {
			if (b->text().isEmpty() || !b->isVisible() || std::ranges::find(seen, b) != seen.end())
				continue;
			seen.push_back(b);
			out.push_back(rust::String(b->text().toStdString() + " " + std::to_string(b->height())));
		}
	};
	for (int i = 0; i < w.tabCount(); i++) {
		w.select(i);
		tukzmon::App::processEvents();
		take(w);
	}
	if (auto pick = w.firstPicker()) {
		pick->show();
		tukzmon::App::processEvents();
		take(*pick);
	}
	QMessageBox box(QMessageBox::Question, "Reset history", "Reset history?", QMessageBox::Yes | QMessageBox::No);
	box.show();
	tukzmon::App::processEvents();
	take(box);
	return out;
}

rust::Vec<rust::String> page_heads(Dialog &d) {
	const App app("offscreen");
	Window w(d);
	openSized(w);
	w.show();
	rust::Vec<rust::String> out;
	for (int i = 0; i < w.tabCount(); i++) {
		w.select(i);
		tukzmon::App::processEvents();
		QStringList heads;
		for (auto *l : w.findChildren<QLabel *>())
			if (l->isVisible() && l->font().bold())
				heads << l->text();
		const auto rules = std::ranges::count_if(w.findChildren<QFrame *>(),
			[](const QFrame *f) { return f->isVisible() && f->frameShape() == QFrame::HLine; });
		out.push_back(rust::String(QString::fromStdString(w.tabText(i)).trimmed().toStdString() + "|" +
			heads.join(";").toStdString() + "|" + std::to_string(rules)));
	}
	return out;
}

rust::Vec<rust::String> question_defaults(Dialog &d) {
	const App app("offscreen");
	Window w(d);
	rust::Vec<rust::String> out;
	QTimer answer;
	QObject::connect(&answer, &QTimer::timeout, [&out] {
		auto *box = qobject_cast<QMessageBox *>(QApplication::activeModalWidget());
		if (!box || !box->isVisible())
			return;
		QString picked = "none";
		for (auto *b : box->findChildren<QPushButton *>())
			if (b->isDefault())
				picked = b->text().remove('&');
		out.push_back(rust::String((box->windowTitle() + " " + picked).toStdString()));
		box->button(QMessageBox::No)->click();
	});
	answer.start(10);
	const bool deleted = w.askDelete("Mine");
	const bool reset = w.askReset();
	out.push_back(rust::String(std::string("yes ") + (deleted ? "1" : "0") + (reset ? "1" : "0")));
	return out;
}

// every box that names what was typed, with the name as a tag
rust::Vec<rust::String> boxes_as_typed(Dialog &d) {
	const App app("offscreen");
	Window w(d);
	const QString name = "<u>Mine</u>";
	rust::Vec<rust::String> out;
	int asked = 0;
	QTimer answer;
	QObject::connect(&answer, &QTimer::timeout, [&out, &asked, &name] {
		QWidget *top = QApplication::activeModalWidget();
		if (!top || !top->isVisible())
			return;
		if (auto *box = qobject_cast<QMessageBox *>(top)) {
			out.push_back(rust::String(QString("%1|%2|%3").arg(box->windowTitle()).arg(int(box->textFormat())).arg(box->text()).toStdString()));
			(box->button(QMessageBox::No) ? box->button(QMessageBox::No) : box->button(QMessageBox::Ok))->click();
		} else if (auto *ask = qobject_cast<QInputDialog *>(top)) {
			// the name that's taken, then Cancel on the ask that comes back
			if (asked++ % 2 == 0) {
				ask->setTextValue(name);
				ask->accept();
			} else {
				ask->reject();
			}
		}
	});
	answer.start(10);
	save_theme_as(d, name.toStdString());
	w.askDelete(name);
	w.askThemeName(false);
	unreadable("/tmp/<b>x</b>.shcl: Permission denied");
	return out;
}

rust::Vec<rust::String> picker_tips(Dialog &d) {
	const App app("offscreen");
	Window w(d);
	rust::Vec<rust::String> out;
	auto pick = w.firstPicker();
	if (!pick)
		return out;
	for (QWidget *c : pick->findChildren<QWidget *>()) {
		if (!(c->focusPolicy() & Qt::TabFocus))
			continue;
		bool inner = false;
		for (QWidget *up = c->parentWidget(); up && up != pick.get(); up = up->parentWidget())
			inner |= qobject_cast<QAbstractSpinBox *>(up) != nullptr;
		if (!inner)
			out.push_back(
				rust::String(QString(c->metaObject()->className()).toStdString() + "|" + c->toolTip().toStdString()));
	}
	pick->reject();
	return out;
}

rust::Vec<rust::String> failure_boxes(Dialog &d) {
	const App app("offscreen");
	Window w(d);
	rust::Vec<rust::String> out;
	int asked = 0;
	QTimer answer;
	QObject::connect(&answer, &QTimer::timeout, [&out, &asked] {
		QWidget *top = QApplication::activeModalWidget();
		if (!top || !top->isVisible())
			return;
		if (auto *box = qobject_cast<QMessageBox *>(top)) {
			out.push_back(rust::String((box->windowTitle() + "|" + box->text()).toStdString()));
			box->button(QMessageBox::Ok)->click();
		} else if (auto *ask = qobject_cast<QInputDialog *>(top)) {
			// a blank name, then Cancel on the ask that comes back after it
			if (asked++ % 2 == 0) {
				ask->setTextValue("");
				ask->accept();
			} else {
				ask->reject();
			}
		}
	});
	answer.start(10);
	w.askThemeName(false);
	save_theme_as(d, "Mine");
	w.askThemeName(true);
	randomize_theme(d);
	out.push_back(rust::String(std::string("saved ") + (w.saveNow() ? "1" : "0")));
	return out;
}

rust::Vec<rust::String> tab_walk(Dialog &d, bool colors, std::size_t from, std::size_t to) {
	const App app("offscreen");
	Window w(d);
	w.show();
	w.activateWindow();
	for (int i = 0; i < w.tabCount(); i++)
		if (QString::fromStdString(w.tabText(i)).trimmed() == (colors ? "Colors" : "Graphs"))
			w.select(i);
	tukzmon::App::processEvents();
	w.moveGraph(int(from), int(to));
	tukzmon::App::processEvents();
	rust::Vec<rust::String> out;
	QWidget *start = w.firstStop(colors);
	if (!start)
		return out;
	start->setFocus(Qt::TabFocusReason);
	tukzmon::App::processEvents();
	for (int i = 0; i < 5000; i++) {
		QWidget *at = QApplication::focusWidget();
		const std::string group = at ? w.groupOf(at) : std::string();
		if (group.empty() || (i > 0 && at == start))
			break;
		if (out.empty() || std::string(out.back()) != group)
			out.push_back(rust::String(group));
		QKeyEvent tab(QEvent::KeyPress, Qt::Key_Tab, Qt::NoModifier);
		QApplication::sendEvent(at, &tab);
		tukzmon::App::processEvents();
	}
	return out;
}

rust::Vec<rust::String> tab_chain(Dialog &d, rust::Str tab) {
	const App app("offscreen");
	Window w(d);
	openSized(w);
	w.show();
	w.activateWindow();
	const QString want = QString::fromUtf8(tab.data(), int(tab.size()));
	for (int i = 0; i < w.tabCount(); i++)
		if (QString::fromStdString(w.tabText(i)).trimmed() == want)
			w.select(i);
	tukzmon::App::processEvents();
	w.searchBox()->setFocus(Qt::TabFocusReason);
	tukzmon::App::processEvents();
	rust::Vec<rust::String> out;
	for (int i = 0; i < 3000; i++) {
		QWidget *at = QApplication::focusWidget();
		if (i > 0 && at == w.searchBox())
			break;
		out.push_back(rust::String(w.stopName(at)));
		if (!at)
			break;
		QKeyEvent key(QEvent::KeyPress, Qt::Key_Tab, Qt::NoModifier);
		QApplication::sendEvent(at, &key);
		tukzmon::App::processEvents();
	}
	return out;
}

rust::Vec<rust::String> wheel_steps(Dialog &d) {
	const App app("offscreen");
	Window w(d);
	openSized(w);
	w.show();
	w.activateWindow();
	tukzmon::App::processEvents();
	// short, so General scrolls
	w.resize(w.width(), 260);
	tukzmon::App::processEvents();
	const Row *row = w.firstSlider();
	QAbstractScrollArea *page = nullptr;
	for (QWidget *p = row ? row->slider->parentWidget() : nullptr; p && !page; p = p->parentWidget())
		page = qobject_cast<QAbstractScrollArea *>(p);
	if (!row || !page || !row->slider->isVisible())
		return {};
	QComboBox *combo = nullptr;
	for (auto *c : w.findChildren<QComboBox *>())
		if (!combo && c->isVisible() && page->isAncestorOf(c) && c->count() > 1)
			combo = c;
	auto *spin = row->spin;
	rust::Vec<rust::String> out;
	auto value = [&] {
		return QString("%1 %2 %3").arg(row->slider->value()).arg(spin->value()).arg(combo ? combo->currentIndex() : -1);
	};
	auto roll = [&](const char *name, QWidget *to, bool focused) {
		if (focused)
			to->setFocus(Qt::OtherFocusReason);
		else
			w.pageList()->setFocus(Qt::OtherFocusReason);
		tukzmon::App::processEvents();
		page->verticalScrollBar()->setValue(0);
		const QString was = value();
		const QPointF at = QPointF(to->rect().center());
		QWheelEvent e(at, QPointF(to->mapToGlobal(at.toPoint())), QPoint(), QPoint(0, -120), Qt::NoButton,
			Qt::NoModifier, Qt::NoScrollPhase, false);
		QApplication::sendEvent(to, &e);
		tukzmon::App::processEvents();
		out.push_back(rust::String(QString("%1%2 same %3 scrolled %4")
				.arg(name, focused ? " focused" : "")
				.arg(int(value() == was))
				.arg(int(page->verticalScrollBar()->value() > 0))
				.toStdString()));
	};
	for (const bool focused : {false, true}) {
		roll("slider", row->slider, focused);
		// a box's own line edit is what's under the pointer
		roll("number", spin->findChild<QLineEdit *>(), focused);
		if (combo)
			roll("dropdown", combo, focused);
	}
	return out;
}

// Each guarded control, wheeled as the user would with the tab list focused, per control "name kept", or what took the focus.
rust::Vec<rust::String> wheel_focus(Dialog &d) {
	const App app("offscreen");
	Window w(d);
	openSized(w);
	w.show();
	w.activateWindow();
	tukzmon::App::processEvents();
	std::map<const QWidget *, std::string> seen;
	for (int i = 0; i < w.tabCount(); i++) {
		w.select(i);
		tukzmon::App::processEvents();
		for (const QPointer<QWidget> &c : w.wheelGuarded()) {
			if (!c || seen.contains(c) || !c->isVisible())
				continue;
			for (QWidget *p = c->parentWidget(); p; p = p->parentWidget())
				if (auto *s = qobject_cast<QScrollArea *>(p)) {
					s->ensureWidgetVisible(c);
					break;
				}
			w.pageList()->setFocus(Qt::OtherFocusReason);
			tukzmon::App::processEvents();
			const QPoint at = c->mapTo(&w, c->rect().center());
			QWidget *under = w.childAt(at);
			std::string &got = seen[c];
			if (!under || (under != c && !c->isAncestorOf(under))) {
				got = "covered";
				continue;
			}
			QWheelEvent e(QPointF(under->mapFrom(&w, at)), QPointF(w.mapToGlobal(at)), QPoint(), QPoint(0, -120), Qt::NoButton, Qt::NoModifier, Qt::NoScrollPhase, false);
			QSpontaneKeyEvent::setSpontaneous(&e);
			QApplication::instance()->notify(under, &e);
			tukzmon::App::processEvents();
			got = w.focusWidget() == w.pageList() ? "kept" : "to " + w.stopName(w.focusWidget());
		}
	}
	rust::Vec<rust::String> out;
	for (const QPointer<QWidget> &c : w.wheelGuarded()) {
		const auto it = seen.find(c);
		out.push_back(rust::String(w.stopName(c) + " " + (it == seen.end() ? "never shown" : it->second)));
	}
	return out;
}

std::int32_t close_at(Dialog &d, rust::Str picks, std::int32_t scroll, rust::Str search) {
	const App app("offscreen");
	Window w(d);
	openSized(w);
	w.show();
	tukzmon::App::processEvents();
	for (const QString &want : QString::fromUtf8(picks.data(), int(picks.size())).split(',', Qt::SkipEmptyParts)) {
		for (int i = 0; i < w.tabCount(); i++)
			if (QString::fromStdString(w.tabText(i)).trimmed() == want)
				w.select(i);
		tukzmon::App::processEvents();
	}
	QScrollArea *page = w.pageScroll();
	if (page)
		page->verticalScrollBar()->setValue(scroll);
	w.searchBox()->setText(QString::fromUtf8(search.data(), int(search.size())));
	tukzmon::App::processEvents();
	const int at = page ? page->verticalScrollBar()->value() : -1;
	w.reject();
	return at;
}

rust::String opened_at(Dialog &d) {
	const App app("offscreen");
	Window w(d);
	openSized(w);
	w.show();
	tukzmon::App::processEvents();
	tukzmon::App::processEvents();
	QStringList dim;
	for (auto &l : w.dimLines())
		dim << QString::fromStdString(l);
	const QScrollArea *page = w.pageScroll();
	return {QString("picked %1 dim %2 scroll %3")
			.arg(QString::fromStdString(w.selectedText()).trimmed(), dim.join(","))
			.arg(page ? page->verticalScrollBar()->value() : -1)
			.toStdString()};
}

rust::Vec<rust::String> slider_clicks(Dialog &d) {
	const App app("offscreen");
	tukzmon::App::setStyle(new BoxStyle);
	Window w(d);
	openSized(w);
	w.show();
	const Row *row = w.firstSlider();
	if (!row)
		return {};
	TrackSlider *s = row->slider;
	for (int i = 0; i < w.tabCount() && !s->isVisible(); i++) {
		w.select(i);
		tukzmon::App::processEvents();
	}
	rust::Vec<rust::String> out;
	auto say = [&out](const std::string &what, int v) { out.push_back(rust::String(what + " " + std::to_string(v))); };
	const QRect handle = s->part(QStyle::SC_SliderHandle);
	say("handle", handle.height());
	say("box", row->spin->height());
	// where the handle's middle sits at t, 0 to 1 along the track
	auto at = [s](double t) {
		const QRect g = s->part(QStyle::SC_SliderGroove);
		const int hw = s->part(QStyle::SC_SliderHandle).width();
		const int x = g.x() + (hw / 2) + int(std::lround(t * (g.width() - hw)));
		return QPointF(QPoint(x, s->height() / 2));
	};
	auto mouse = [s](QEvent::Type type, QPointF p, Qt::MouseButton b, Qt::MouseButtons held) {
		QMouseEvent e(type, p, s->mapToGlobal(p), b, held, Qt::NoModifier);
		QApplication::sendEvent(s, &e);
		tukzmon::App::processEvents();
	};
	auto click = [&](QPointF p) {
		mouse(QEvent::MouseButtonPress, p, Qt::LeftButton, Qt::LeftButton);
		mouse(QEvent::MouseButtonRelease, p, Qt::LeftButton, Qt::NoButton);
	};
	click(at(0.8));
	say("jump", s->value());
	const QRect now = s->part(QStyle::SC_SliderHandle);
	click(QPointF(now.left() + 1, now.center().y()));
	say("grab", s->value());
	mouse(QEvent::MouseButtonPress, at(0.2), Qt::LeftButton, Qt::LeftButton);
	mouse(QEvent::MouseMove, at(0.5), Qt::NoButton, Qt::LeftButton);
	mouse(QEvent::MouseButtonRelease, at(0.5), Qt::LeftButton, Qt::NoButton);
	say("drag", s->value());
	return out;
}

rust::Vec<rust::String> window_fit(Dialog &d, rust::Str screens) {
	const App app("offscreen:configfile=" + QByteArray(screens.data(), qsizetype(screens.size())));
	tukzmon::App::setStyle(new BoxStyle);
	Window w(d);
	openSized(w);
	w.show();
	tukzmon::App::processEvents();
	auto rect = [](const char *what, const QRect &r) {
		return rust::String(std::string(what) + " " + std::to_string(r.x()) + " " + std::to_string(r.y()) + " " +
			std::to_string(r.width()) + " " + std::to_string(r.height()));
	};
	rust::Vec<rust::String> out;
	out.push_back(rect("room", w.screen()->availableGeometry()));
	out.push_back(rect("frame", w.frameGeometry()));
	for (int i = 0; i < w.tabCount(); i++) {
		if (!w.isLeaf(i))
			continue;
		w.select(i);
		tukzmon::App::processEvents();
		out.push_back(rust::String(QString::fromStdString(w.tabText(i)).trimmed().toStdString() + " " + w.scrollNow()));
	}
	return out;
}

rust::Vec<rust::String> page_scroll_bars(Dialog &d, rust::Str screens, std::int32_t points) {
	const App app("offscreen:configfile=" + QByteArray(screens.data(), qsizetype(screens.size())));
	tukzmon::App::setStyle(new BoxStyle);
	QFont font = QApplication::font();
	font.setPointSize(points);
	QApplication::setFont(font);
	Window w(d);
	openSized(w);
	w.show();
	rust::Vec<rust::String> out;
	for (int i = 0; i < w.tabCount(); i++) {
		if (!w.isLeaf(i))
			continue;
		w.select(i);
		tukzmon::App::processEvents();
		for (const auto *s : w.findChildren<QScrollArea *>())
			if (s->isVisible())
				out.push_back(rust::String(QString::fromStdString(w.tabText(i)).trimmed().toStdString() + " " +
					std::to_string(int(s->horizontalScrollBar()->isVisible())) + " " +
					std::to_string(int(s->verticalScrollBar()->isVisible()))));
	}
	return out;
}

rust::Vec<rust::String> squeezed(Dialog &d, rust::Str screens) {
	const App app("offscreen:configfile=" + QByteArray(screens.data(), qsizetype(screens.size())));
	tukzmon::App::setStyle(new BoxStyle);
	Window w(d);
	openSized(w);
	w.show();
	rust::Vec<rust::String> out;
	for (int i = 0; i < w.tabCount(); i++) {
		if (!w.isLeaf(i))
			continue;
		w.select(i);
		tukzmon::App::processEvents();
		for (const auto *c : w.findChildren<QComboBox *>())
			if (c->isVisible() && c->width() < c->sizeHint().width())
				out.push_back(rust::String(QString::fromStdString(w.tabText(i)).trimmed().toStdString() + ": " +
					c->accessibleName().toStdString() + " " + std::to_string(c->width()) + " of " +
					std::to_string(c->sizeHint().width())));
	}
	return out;
}

rust::Vec<std::uint64_t> soak_heap(Dialog &d, std::size_t rounds, std::size_t every, double step) {
	const App app("offscreen");
	tukzmon::App::setStyle(new BoxStyle);
	Window w(d);
	openSized(w);
	w.show();
	QApplication::processEvents();
	rust::Vec<std::uint64_t> out;
	out.reserve((rounds / std::max<std::size_t>(every, 1)) + 1);
	for (std::size_t round = 1; round <= rounds; round++) {
		w.soakRound(round, step);
		if (every > 0 && round % every == 0) {
			// the style's pixmaps fill a cache Qt bounds, and each Randomize
			// adds new ones, which would hide a leak's growth
			QPixmapCache::clear();
			// in use, from the arenas and from mmap, as heaptrack counts it
			const struct mallinfo2 m = mallinfo2();
			out.push_back(std::uint64_t(m.uordblks) + std::uint64_t(m.hblkhd));
		}
	}
	return out;
}

rust::Vec<rust::String> woken_by_signal(Dialog &d) {
	const App app("offscreen");
	Window w(d);
	w.show();
	tukzmon::App::processEvents();
	w.setWindowState(Qt::WindowMinimized);
	tukzmon::App::processEvents();
	rust::Vec<rust::String> out;
	auto handler = [] {
		struct sigaction now{};
		sigaction(SIGUSR1, nullptr, &now);
		return now.sa_handler == SIG_DFL ? std::string("default") : std::string("caught");
	};
	{
		int woken = 0;
		const Wake wake([&] {
			woken++;
			comeForward(w);
		});
		out.push_back(rust::String("while open " + handler()));
		std::raise(SIGUSR1);
		QElapsedTimer t;
		t.start();
		while (!woken && t.elapsed() < 2000)
			tukzmon::App::processEvents(QEventLoop::WaitForMoreEvents, 50);
		out.push_back(rust::String("woken " + std::to_string(woken)));
		out.push_back(rust::String(w.isMinimized() ? "minimized" : "shown"));
	}
	out.push_back(rust::String("after " + handler()));
	return out;
}

rust::Vec<rust::String> exit_on_close(Dialog &d) {
	const App app("offscreen");
	rust::Vec<rust::String> out;
	const std::array<std::string, 3> ways{"cancel", "esc", "close"};
	for (const auto &way : ways) {
		Window w(d);
		openSized(w);
		bool closed = false;
		QTimer::singleShot(0, &w, [&w, &way, &closed] {
			closed = true;
			if (way == "cancel") {
				for (auto *b : w.findChildren<QPushButton *>())
					if (b->isVisible() && b->text() == "&Cancel") {
						b->click();
						return;
					}
				closed = false;
			} else if (way == "esc") {
				QKeyEvent esc(QEvent::KeyPress, Qt::Key_Escape, Qt::NoModifier);
				QApplication::sendEvent(&w, &esc);
			} else {
				w.close();
			}
		});
		// so a way that doesn't close can't hang the test
		QTimer::singleShot(5000, &w, [&w, &closed] {
			closed = false;
			w.done(QDialog::Accepted);
		});
		const int code = shownUntilClosed(w);
		out.push_back(rust::String(way + " " + (closed && w.isHidden() ? std::to_string(code) : "stayed open")));
	}
	return out;
}

namespace {
std::vector<std::string> &heard() {
	static std::vector<std::string> said;
	return said;
}

void hear(QtMsgType, const QMessageLogContext &, const QString &m) { heard().push_back(m.toStdString()); }
} // namespace

rust::Vec<rust::String> qt_warnings() {
	heard().clear();
	const QtMessageHandler was = qInstallMessageHandler(hear);
	{
		const App app("offscreen");
		// a standard icon reads its image through the image format plugins
		const QPixmap icon = QApplication::style()->standardIcon(QStyle::SP_DialogOkButton).pixmap(16);
		if (icon.isNull())
			heard().emplace_back("no icon");
	}
	qInstallMessageHandler(was);
	rust::Vec<rust::String> out;
	for (const auto &m : heard())
		out.push_back(rust::String(m));
	return out;
}

} // namespace tukzmon
