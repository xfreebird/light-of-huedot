#ifndef LIGHTOFHUEDOT_SLEEP_H
#define LIGHTOFHUEDOT_SLEEP_H

#include <gio/gio.h>
#include <stdbool.h>

G_BEGIN_DECLS

// The computer's going to sleep and waking, as systemd's logind tells it on the system bus. Where there is
// no logind nothing is ever told, and nothing goes wrong.
//
// logind waits a few seconds with sleeping (five, unless the computer is set up otherwise) for every program
// that holds a lock of the kind "delay". The app holds one while a show plays, does what it has to do when it
// hears of the sleep, and then lets the lock go.
typedef struct HuedotSleep HuedotSleep;

// Called on the main loop: true when the computer is about to sleep, false when it is awake again.
typedef void (*HuedotSleepCallback)(bool sleeps, void *data);

HuedotSleep *huedot_sleep_new(HuedotSleepCallback callback, void *data);

// Takes the lock, or lets it go. `who` and `why` are what the computer lists the lock with.
void huedot_sleep_hold(HuedotSleep *sleep, bool hold, const char *who, const char *why);

// Whether the lock is held at this moment. It takes a moment to be given.
bool huedot_sleep_is_held(const HuedotSleep *sleep);

void huedot_sleep_free(HuedotSleep *sleep);

G_END_DECLS

#endif
