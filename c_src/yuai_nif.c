#include <erl_nif.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef struct YuaiVmHandle YuaiVmHandle;

extern uint8_t* yuai_compile(const uint8_t* src_ptr, size_t src_len, size_t* out_len);
extern YuaiVmHandle* yuai_vm_init_with_target(
    const uint8_t* bundle_ptr, size_t bundle_len,
    const char* route_json, const char* target_json,
    char** out_batch_json);
extern YuaiVmHandle* yuai_vm_restore(
    const uint8_t* bundle_ptr, size_t bundle_len,
    const uint8_t* snap_ptr, size_t snap_len);
extern char* yuai_vm_dispatch(YuaiVmHandle* vm, const char* input_json);
extern char* yuai_vm_set_target(YuaiVmHandle* vm, const char* target_json);
extern char* yuai_vm_tree_json(const YuaiVmHandle* vm);
extern uint8_t* yuai_vm_snapshot(const YuaiVmHandle* vm, size_t* out_len);
extern void yuai_vm_free(YuaiVmHandle* vm);
extern uint8_t* yuai_snapshot_sign(
    const uint8_t* snap_ptr, size_t snap_len,
    const uint8_t* secret_ptr, size_t secret_len,
    size_t* out_len);
extern uint8_t* yuai_snapshot_verify(
    const uint8_t* signed_ptr, size_t signed_len,
    const uint8_t* secret_ptr, size_t secret_len,
    size_t* out_len);
extern void yuai_string_free(char* ptr);
extern void yuai_bytes_free(uint8_t* ptr, size_t len);

typedef struct {
    YuaiVmHandle* handle;
} VmRes;

static ErlNifResourceType* VM_RES_TYPE = NULL;

static void vm_res_dtor(ErlNifEnv* env, void* obj) {
    (void)env;
    VmRes* res = (VmRes*)obj;
    if (res->handle) {
        yuai_vm_free(res->handle);
        res->handle = NULL;
    }
}

static int load(ErlNifEnv* env, void** priv_data, ERL_NIF_TERM load_info) {
    (void)priv_data;
    (void)load_info;
    VM_RES_TYPE = enif_open_resource_type(
        env, NULL, "YuaiVmHandle", vm_res_dtor, ERL_NIF_RT_CREATE | ERL_NIF_RT_TAKEOVER, NULL);
    return VM_RES_TYPE == NULL ? -1 : 0;
}

static ERL_NIF_TERM make_ok_bin(ErlNifEnv* env, const uint8_t* data, size_t len) {
    ERL_NIF_TERM bin;
    unsigned char* dst = enif_make_new_binary(env, len, &bin);
    if (len > 0 && data) {
        memcpy(dst, data, len);
    }
    return enif_make_tuple2(env, enif_make_atom(env, "ok"), bin);
}

static ERL_NIF_TERM make_error(ErlNifEnv* env, const char* msg) {
    ERL_NIF_TERM bin;
    size_t len = strlen(msg);
    unsigned char* dst = enif_make_new_binary(env, len, &bin);
    memcpy(dst, msg, len);
    return enif_make_tuple2(env, enif_make_atom(env, "error"), bin);
}

static char* bin_to_cstr(const ErlNifBinary* bin) {
    char* s = (char*)malloc(bin->size + 1);
    if (!s) return NULL;
    memcpy(s, bin->data, bin->size);
    s[bin->size] = '\0';
    return s;
}

static ERL_NIF_TERM nif_compile(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[]) {
    ErlNifBinary src;
    if (argc != 1 || !enif_inspect_binary(env, argv[0], &src) || src.size == 0) {
        return make_error(env, "empty_source");
    }
    size_t out_len = 0;
    uint8_t* ptr = yuai_compile(src.data, src.size, &out_len);
    if (!ptr) return make_error(env, "compile_failed");
    ERL_NIF_TERM res = make_ok_bin(env, ptr, out_len);
    yuai_bytes_free(ptr, out_len);
    return res;
}

static ERL_NIF_TERM nif_snapshot_sign(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[]) {
    ErlNifBinary snap, secret;
    if (argc != 2 || !enif_inspect_binary(env, argv[0], &snap) ||
        !enif_inspect_binary(env, argv[1], &secret) || snap.size == 0 || secret.size == 0) {
        return make_error(env, "invalid_args");
    }
    size_t out_len = 0;
    uint8_t* ptr = yuai_snapshot_sign(snap.data, snap.size, secret.data, secret.size, &out_len);
    if (!ptr) return make_error(env, "sign_failed");
    ERL_NIF_TERM res = make_ok_bin(env, ptr, out_len);
    yuai_bytes_free(ptr, out_len);
    return res;
}

static ERL_NIF_TERM nif_snapshot_verify(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[]) {
    ErlNifBinary signed_snap, secret;
    if (argc != 2 || !enif_inspect_binary(env, argv[0], &signed_snap) ||
        !enif_inspect_binary(env, argv[1], &secret) || signed_snap.size == 0 || secret.size == 0) {
        return make_error(env, "invalid_args");
    }
    size_t out_len = 0;
    uint8_t* ptr = yuai_snapshot_verify(
        signed_snap.data, signed_snap.size, secret.data, secret.size, &out_len);
    if (!ptr) return make_error(env, "invalid_signature");
    ERL_NIF_TERM res = make_ok_bin(env, ptr, out_len);
    yuai_bytes_free(ptr, out_len);
    return res;
}

static ERL_NIF_TERM nif_vm_init_with_target(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[]) {
    ErlNifBinary bundle, route, target;
    if (argc != 3 || !enif_inspect_binary(env, argv[0], &bundle) ||
        !enif_inspect_binary(env, argv[1], &route) ||
        !enif_inspect_binary(env, argv[2], &target)) {
        return make_error(env, "invalid_args");
    }
    char* route_c = bin_to_cstr(&route);
    char* target_c = bin_to_cstr(&target);
    char* out_batch = NULL;
    YuaiVmHandle* h = yuai_vm_init_with_target(bundle.data, bundle.size, route_c, target_c, &out_batch);
    free(route_c);
    free(target_c);
    if (!h) {
        if (out_batch) yuai_string_free(out_batch);
        return make_error(env, "vm_init_failed");
    }

    VmRes* res = (VmRes*)enif_alloc_resource(VM_RES_TYPE, sizeof(VmRes));
    res->handle = h;
    ERL_NIF_TERM res_term = enif_make_resource(env, res);
    enif_release_resource(res);

    ERL_NIF_TERM batch_bin;
    size_t blen = out_batch ? strlen(out_batch) : 0;
    unsigned char* dst = enif_make_new_binary(env, blen, &batch_bin);
    if (blen > 0) memcpy(dst, out_batch, blen);
    if (out_batch) yuai_string_free(out_batch);

    return enif_make_tuple3(env, enif_make_atom(env, "ok"), res_term, batch_bin);
}

static ERL_NIF_TERM nif_vm_restore(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[]) {
    ErlNifBinary bundle, snap;
    if (argc != 2 || !enif_inspect_binary(env, argv[0], &bundle) ||
        !enif_inspect_binary(env, argv[1], &snap)) {
        return make_error(env, "invalid_args");
    }
    YuaiVmHandle* h = yuai_vm_restore(bundle.data, bundle.size, snap.data, snap.size);
    if (!h) return make_error(env, "vm_restore_failed");
    VmRes* res = (VmRes*)enif_alloc_resource(VM_RES_TYPE, sizeof(VmRes));
    res->handle = h;
    ERL_NIF_TERM res_term = enif_make_resource(env, res);
    enif_release_resource(res);
    return enif_make_tuple2(env, enif_make_atom(env, "ok"), res_term);
}

static ERL_NIF_TERM nif_vm_dispatch(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[]) {
    VmRes* res = NULL;
    ErlNifBinary input;
    if (argc != 2 || !enif_get_resource(env, argv[0], VM_RES_TYPE, (void**)&res) ||
        !res->handle || !enif_inspect_binary(env, argv[1], &input)) {
        return make_error(env, "invalid_args");
    }
    char* in_c = bin_to_cstr(&input);
    char* out = yuai_vm_dispatch(res->handle, in_c);
    free(in_c);
    if (!out) return make_ok_bin(env, (const uint8_t*)"", 0);
    ERL_NIF_TERM term = make_ok_bin(env, (const uint8_t*)out, strlen(out));
    yuai_string_free(out);
    return term;
}

static ERL_NIF_TERM nif_vm_set_target(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[]) {
    VmRes* res = NULL;
    ErlNifBinary target;
    if (argc != 2 || !enif_get_resource(env, argv[0], VM_RES_TYPE, (void**)&res) ||
        !res->handle || !enif_inspect_binary(env, argv[1], &target)) {
        return make_error(env, "invalid_args");
    }
    char* t_c = bin_to_cstr(&target);
    char* out = yuai_vm_set_target(res->handle, t_c);
    free(t_c);
    if (!out) return make_ok_bin(env, (const uint8_t*)"", 0);
    ERL_NIF_TERM term = make_ok_bin(env, (const uint8_t*)out, strlen(out));
    yuai_string_free(out);
    return term;
}

static ERL_NIF_TERM nif_vm_tree_json(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[]) {
    VmRes* res = NULL;
    if (argc != 1 || !enif_get_resource(env, argv[0], VM_RES_TYPE, (void**)&res) || !res->handle) {
        return make_error(env, "invalid_args");
    }
    char* out = yuai_vm_tree_json(res->handle);
    if (!out) return make_error(env, "tree_failed");
    ERL_NIF_TERM term = make_ok_bin(env, (const uint8_t*)out, strlen(out));
    yuai_string_free(out);
    return term;
}

static ERL_NIF_TERM nif_vm_snapshot(ErlNifEnv* env, int argc, const ERL_NIF_TERM argv[]) {
    VmRes* res = NULL;
    if (argc != 1 || !enif_get_resource(env, argv[0], VM_RES_TYPE, (void**)&res) || !res->handle) {
        return make_error(env, "invalid_args");
    }
    size_t out_len = 0;
    uint8_t* ptr = yuai_vm_snapshot(res->handle, &out_len);
    if (!ptr) return make_error(env, "snapshot_failed");
    ERL_NIF_TERM term = make_ok_bin(env, ptr, out_len);
    yuai_bytes_free(ptr, out_len);
    return term;
}

static ErlNifFunc nif_funcs[] = {
    {"compile", 1, nif_compile, 0},
    {"snapshot_sign", 2, nif_snapshot_sign, 0},
    {"snapshot_verify", 2, nif_snapshot_verify, 0},
    {"vm_init_with_target", 3, nif_vm_init_with_target, 0},
    {"vm_restore", 2, nif_vm_restore, 0},
    {"vm_dispatch", 2, nif_vm_dispatch, 0},
    {"vm_set_target", 2, nif_vm_set_target, 0},
    {"vm_tree_json", 1, nif_vm_tree_json, 0},
    {"vm_snapshot", 1, nif_vm_snapshot, 0},
};

ERL_NIF_INIT(Elixir.Yuai.Native, nif_funcs, load, NULL, NULL, NULL)
