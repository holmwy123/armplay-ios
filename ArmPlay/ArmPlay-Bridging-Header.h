#ifndef ArmPlayBridging_h
#define ArmPlayBridging_h
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

// The libretro API, as much of it as ArmPlay's host uses (the cores themselves are loaded with dlopen).
struct retro_game_info { const char *path; const void *data; size_t size; const char *meta; };
struct retro_system_info { const char *library_name; const char *library_version; const char *valid_extensions; bool need_fullpath; bool block_extract; };
struct retro_game_geometry { unsigned base_width; unsigned base_height; unsigned max_width; unsigned max_height; float aspect_ratio; };
struct retro_system_timing { double fps; double sample_rate; };
struct retro_system_av_info { struct retro_game_geometry geometry; struct retro_system_timing timing; };
struct retro_variable { const char *key; const char *value; };

typedef bool (*retro_environment_t)(unsigned cmd, void *data);
typedef void (*retro_video_refresh_t)(const void *data, unsigned width, unsigned height, size_t pitch);
typedef void (*retro_audio_sample_t)(int16_t left, int16_t right);
typedef size_t (*retro_audio_sample_batch_t)(const int16_t *data, size_t frames);
typedef void (*retro_input_poll_t)(void);
typedef int16_t (*retro_input_state_t)(unsigned port, unsigned device, unsigned index, unsigned id);

typedef void (*retro_void_fn)(void);
typedef unsigned (*retro_api_version_fn)(void);
typedef void (*retro_set_environment_fn)(retro_environment_t);
typedef void (*retro_set_video_refresh_fn)(retro_video_refresh_t);
typedef void (*retro_set_audio_sample_fn)(retro_audio_sample_t);
typedef void (*retro_set_audio_sample_batch_fn)(retro_audio_sample_batch_t);
typedef void (*retro_set_input_poll_fn)(retro_input_poll_t);
typedef void (*retro_set_input_state_fn)(retro_input_state_t);
typedef void (*retro_get_system_info_fn)(struct retro_system_info *info);
typedef void (*retro_get_system_av_info_fn)(struct retro_system_av_info *info);
typedef bool (*retro_load_game_fn)(const struct retro_game_info *game);
typedef void *(*retro_get_memory_data_fn)(unsigned id);
typedef size_t (*retro_get_memory_size_fn)(unsigned id);
typedef size_t (*retro_serialize_size_fn)(void);
typedef bool (*retro_serialize_fn)(void *data, size_t size);
typedef bool (*retro_unserialize_fn)(const void *data, size_t size);
void armplay_log_line(const char *line);          // (defined in Log.swift)
void *armplay_log_fn(void);                         // (LogBridge.c: the log function a core is given)
void armplay_install_crash_handler(int fd);       // (LogBridge.c: crash reports with the fault address and registers)
#endif
