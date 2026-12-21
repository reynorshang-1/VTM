#include "VTMQwen.h"

#include <llama/llama.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

enum {
    context_tokens = 1024,
    max_prompt_tokens = 640,
    max_output_tokens = 192,
};

struct VTMQwen {
    struct llama_model *model;
    struct llama_context *context;
};

static pthread_once_t llama_init_once = PTHREAD_ONCE_INIT;

static void initialize_llama_backend(void) {
#if defined(__linux__)
    ggml_backend_load_all();
#endif
    llama_backend_init();
}

VTMQwen *vtm_qwen_open(const char *path, bool prefer_metal) {
    pthread_once(&llama_init_once, initialize_llama_backend);
    VTMQwen *session = calloc(1, sizeof(*session));
    if (session == NULL) {
        return NULL;
    }

    struct llama_model_params model_params = llama_model_default_params();
    model_params.n_gpu_layers = prefer_metal && llama_supports_gpu_offload() ? -1 : 0;
    session->model = llama_model_load_from_file(path, model_params);
    if (session->model == NULL) {
        vtm_qwen_close(session);
        return NULL;
    }

    struct llama_context_params context_params = llama_context_default_params();
    context_params.n_ctx = context_tokens;
    context_params.n_batch = max_prompt_tokens;
    context_params.n_ubatch = 128;
    context_params.n_threads = 4;
    context_params.n_threads_batch = 4;
    session->context = llama_init_from_model(session->model, context_params);
    if (session->context == NULL) {
        vtm_qwen_close(session);
        return NULL;
    }
    return session;
}

void vtm_qwen_close(VTMQwen *session) {
    if (session == NULL) {
        return;
    }
    if (session->context != NULL) {
        llama_free(session->context);
    }
    if (session->model != NULL) {
        llama_model_free(session->model);
    }
    free(session);
}

static int decode_tokens(struct llama_context *context, struct llama_batch_ext *batch,
                         const llama_token *tokens, int32_t count, llama_pos first_pos) {
    llama_batch_ext_clear(batch);
    for (int32_t offset = 0; offset < count; ++offset) {
        int32_t index = llama_batch_ext_add_token(batch, 0, tokens[offset]);
        llama_pos position = first_pos + offset;
        if (index < 0 ||
            !llama_batch_ext_set_pos(batch, index, &position) ||
            !llama_batch_ext_set_output_logits(batch, index, offset == count - 1)) {
            return -1;
        }
    }
    return llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch);
}

int32_t vtm_qwen_generate(VTMQwen *session, const char *prompt, char *output, size_t capacity,
                          int32_t output_limit) {
    if (session == NULL || prompt == NULL || output == NULL || capacity < 2 || capacity > INT32_MAX ||
        output_limit < 1 || output_limit > max_output_tokens) {
        return -2;
    }
    size_t prompt_bytes = strlen(prompt);
    if (prompt_bytes > INT32_MAX) {
        return -1;
    }

    const struct llama_vocab *vocab = llama_model_get_vocab(session->model);
    llama_token input[max_prompt_tokens];
    int32_t input_count = llama_tokenize(vocab, prompt, (int32_t)prompt_bytes,
                                         input, max_prompt_tokens, false, true);
    if (input_count <= 0 || (uint32_t)(input_count + output_limit) > llama_n_ctx(session->context)) {
        return -1;
    }

    struct llama_context *context = session->context;
    llama_memory_clear(llama_get_memory(context), true);
    struct llama_batch_ext *batch = llama_batch_ext_init(context);
    struct llama_sampler *sampler = llama_sampler_init_greedy();
    int32_t result = -2;
    if (batch == NULL || sampler == NULL || decode_tokens(context, batch, input, input_count, 0) != 0) {
        goto finish;
    }

    const char end[] = "<|im_end|>";
    llama_token chat_end = LLAMA_TOKEN_NULL;
    if (llama_tokenize(vocab, end, sizeof(end) - 1, &chat_end, 1, false, true) != 1) {
        chat_end = LLAMA_TOKEN_NULL;
    }

    llama_token output_tokens[max_output_tokens];
    int32_t count = 0;
    for (;;) {
        llama_token token = llama_sampler_sample(sampler, context, -1);
        if (token == LLAMA_TOKEN_NULL) {
            goto finish;
        }
        if (llama_vocab_is_eog(vocab, token) || token == chat_end) {
            break;
        }
        if (count == output_limit) {
            result = -3;
            goto finish;
        }
        output_tokens[count++] = token;
        if (decode_tokens(context, batch, &token, 1, input_count + count - 1) != 0) {
            goto finish;
        }
    }

    int32_t bytes = llama_detokenize(vocab, output_tokens, count, output, (int32_t)capacity - 1, true, false);
    if (bytes < 0) {
        result = -4;
        goto finish;
    }
    output[bytes] = '\0';
    result = bytes;

finish:
    if (sampler != NULL) {
        llama_sampler_free(sampler);
    }
    if (batch != NULL) {
        llama_batch_ext_free(batch);
    }
    return result;
}
