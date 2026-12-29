#ifndef LIGHTOFHUEDOT_ASPECT_H
#define LIGHTOFHUEDOT_ASPECT_H

#include <gtk/gtk.h>

G_BEGIN_DECLS

// A widget with one child that is always as tall as its width divided by `ratio`, however wide it is made.
// The pictures of the shows are 3:2 in cards whose width follows the window; GTK has no widget that asks
// for its height from its width by a ratio (GtkAspectFrame only places its child inside what it is given),
// and that question can only be answered by a widget class, which Swift cannot declare.
//
// `minimum_width` and `natural_width` are what it asks for across.
GtkWidget *huedot_aspect_new(double ratio, int minimum_width, int natural_width);

void huedot_aspect_set_child(GtkWidget *aspect, GtkWidget *child);

G_END_DECLS

#endif
