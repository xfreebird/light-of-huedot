#include "huedot_aspect.h"
#include <math.h>

typedef struct {
    GtkWidget parent_instance;
    GtkWidget *child;
    double ratio;
    int minimum_width;
    int natural_width;
} HuedotAspect;

typedef struct {
    GtkWidgetClass parent_class;
} HuedotAspectClass;

G_DEFINE_TYPE(HuedotAspect, huedot_aspect, GTK_TYPE_WIDGET)

static GtkSizeRequestMode huedot_aspect_get_request_mode(GtkWidget *widget) {
    return GTK_SIZE_REQUEST_HEIGHT_FOR_WIDTH;
}

static void huedot_aspect_measure(GtkWidget *widget, GtkOrientation orientation, int for_size, int *minimum,
                                  int *natural, int *minimum_baseline, int *natural_baseline) {
    HuedotAspect *self = (HuedotAspect *)widget;
    if (orientation == GTK_ORIENTATION_HORIZONTAL) {
        *minimum = self->minimum_width;
        *natural = self->natural_width;
    } else if (for_size > 0) {
        *minimum = *natural = (int)ceil(for_size / self->ratio);
    } else {
        *minimum = (int)ceil(self->minimum_width / self->ratio);
        *natural = (int)ceil(self->natural_width / self->ratio);
    }
    *minimum_baseline = -1;
    *natural_baseline = -1;
}

static void huedot_aspect_size_allocate(GtkWidget *widget, int width, int height, int baseline) {
    HuedotAspect *self = (HuedotAspect *)widget;
    if (self->child) gtk_widget_allocate(self->child, width, height, -1, NULL);
}

static void huedot_aspect_dispose(GObject *object) {
    HuedotAspect *self = (HuedotAspect *)object;
    g_clear_pointer(&self->child, gtk_widget_unparent);
    G_OBJECT_CLASS(huedot_aspect_parent_class)->dispose(object);
}

static void huedot_aspect_class_init(HuedotAspectClass *klass) {
    GtkWidgetClass *widget_class = GTK_WIDGET_CLASS(klass);
    G_OBJECT_CLASS(klass)->dispose = huedot_aspect_dispose;
    widget_class->get_request_mode = huedot_aspect_get_request_mode;
    widget_class->measure = huedot_aspect_measure;
    widget_class->size_allocate = huedot_aspect_size_allocate;
}

static void huedot_aspect_init(HuedotAspect *self) {
    self->ratio = 1.5;
    self->minimum_width = 1;
    self->natural_width = 1;
}

GtkWidget *huedot_aspect_new(double ratio, int minimum_width, int natural_width) {
    HuedotAspect *self = g_object_new(huedot_aspect_get_type(), NULL);
    self->ratio = ratio > 0 ? ratio : 1.5;
    self->minimum_width = minimum_width > 0 ? minimum_width : 1;
    self->natural_width = natural_width > self->minimum_width ? natural_width : self->minimum_width;
    return GTK_WIDGET(self);
}

void huedot_aspect_set_child(GtkWidget *aspect, GtkWidget *child) {
    HuedotAspect *self = (HuedotAspect *)aspect;
    if (self->child == child) return;
    g_clear_pointer(&self->child, gtk_widget_unparent);
    self->child = child;
    if (child) gtk_widget_set_parent(child, aspect);
}
