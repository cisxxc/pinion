// What Pinion's core offers to Swift. Written by hand: keep it the same as src/lib.rs.
//
// Every call takes and gives JSON. An answer has either "ok" or "error", and has to be given back to pinion_free.
// They block until they're done, so none of them belongs on the main thread.
#ifndef PINION_CORE_H
#define PINION_CORE_H

/// Hears about something while a call is running, on a thread of the core's own.
typedef void (*pinion_tell)(void *context, const char *json);
/// Is asked something, and answers with text made by strdup. NULL gives up.
typedef char *(*pinion_ask)(void *context, const char *json);

char *pinion_sign_in(const char *request, pinion_ask ask, void *context);
char *pinion_prepare(const char *request);
char *pinion_pair(const char *request, pinion_tell tell, void *context);
char *pinion_device(const char *request);
char *pinion_install(const char *request, pinion_tell tell, void *context);
char *pinion_remove(const char *request);
char *pinion_renew(const char *request);
char *pinion_save(const char *request, pinion_tell tell, void *context);
char *pinion_put_back(const char *request, pinion_tell tell, void *context);
char *pinion_app_ids(const char *request);
char *pinion_send(const char *request, pinion_tell tell, void *context);
char *pinion_loopback(const char *request);
void pinion_cancel(const char *id);
void pinion_free(char *answer);

#endif
