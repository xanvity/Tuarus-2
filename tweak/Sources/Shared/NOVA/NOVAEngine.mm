#import "NOVA.h"
#include <llama.h>
#include <algorithm>
#include <string>
#include <vector>
#include <stdint.h>
#include <stdlib.h>

static BOOL SGNOVAReady = NO;
static BOOL SGNOVAModelLoaded = NO;
static dispatch_once_t SGNOVAInitOnce;
static struct llama_model *SGNOVAModel = NULL;
static struct llama_context *SGNOVAContext = NULL;
static dispatch_queue_t SGNOVAEngineQueue;

static BOOL SGNOVABatchSetTokens(llama_batch_ext *batch,
                                  const llama_token *tokens,
                                  int32_t count,
                                  int32_t capacity,
                                  llama_pos startPosition) {
    if (!batch || !tokens || count <= 0 || count > capacity) return NO;

    llama_batch_ext_clear(batch);
    for (int32_t i = 0; i < count; ++i) {
        const int32_t index = llama_batch_ext_add_token(batch, 0, tokens[i]);
        if (index < 0 || index >= count) {
            llama_batch_ext_clear(batch);
            return NO;
        }
        const llama_pos position = startPosition + i;
        llama_batch_ext_set_pos(batch, index, &position);
    }

    // The sampler needs logits for the final token in the most recently
    // processed batch. Keep this output flag on every chunk.
    llama_batch_ext_set_output_logits(batch, count - 1, true);
    return YES;
}

BOOL SGNOVAEngineInitialize(void) {
    dispatch_once(&SGNOVAInitOnce, ^{
        llama_backend_init();
        SGNOVAEngineQueue = dispatch_queue_create("com.taurus.nova.engine", DISPATCH_QUEUE_SERIAL);
        SGNOVAReady = YES;
    });
    return SGNOVAReady;
}

BOOL SGNOVAEngineLoadModelAtPath(const char *path) {
    if (!path || !path[0] || !SGNOVAEngineInitialize()) return NO;
    __block BOOL loaded = NO;
    dispatch_sync(SGNOVAEngineQueue, ^{
        if (SGNOVAModelLoaded && SGNOVAModel && SGNOVAContext) {
            loaded = YES;
            return;
        }

        struct llama_model_params modelParams = llama_model_default_params();
        // Keep model weights on CPU on iPhone: full Metal offload can exhaust the app's memory budget
        // before llama.cpp returns a context, leaving NOVA stuck in a generic load-failed state.
        modelParams.n_gpu_layers = 0;
        modelParams.load_mode = LLAMA_LOAD_MODE_MMAP;
        SGNOVAModel = llama_model_load_from_file(path, modelParams);
        if (!SGNOVAModel) return;

        struct llama_context_params contextParams = llama_context_default_params();
        // Keep the working set small enough for Spotify + Taurus on 4 GB iPhones.
        // The model is already memory-mapped; a 1024-token context and smaller batches
        // substantially reduce KV-cache and compute-buffer pressure during initialization.
        // AI Concert needs room for the structured choreography response as well
        // as the chat-template prompt. A 1024-token context could reject a valid
        // request before inference began, producing responseChars=0 forever.
        contextParams.n_ctx = 2048;
        contextParams.n_batch = 64;
        contextParams.n_ubatch = 32;
        contextParams.n_threads = 4;
        contextParams.n_threads_batch = 2;
        contextParams.offload_kqv = false;

        SGNOVAContext = llama_init_from_model(SGNOVAModel, contextParams);
        if (!SGNOVAContext) {
            llama_model_free(SGNOVAModel);
            SGNOVAModel = NULL;
            return;
        }

        SGNOVAModelLoaded = YES;
        loaded = YES;
    });
    return loaded;
}

NSString *SGNOVAEngineGenerate(NSString *prompt, NSInteger maxTokens) {
    if (!prompt.length || !SGNOVAEngineIsModelLoaded()) return nil;

    __block NSString *result = nil;
    dispatch_sync(SGNOVAEngineQueue, ^{
        if (!SGNOVAModel || !SGNOVAContext) return;

        const llama_vocab *vocab = llama_model_get_vocab(SGNOVAModel);
        const char *templateText = llama_model_chat_template(SGNOVAModel, nullptr);
        if (!vocab || !templateText) return;

        // Structured concert requests use a short system instruction. The former
        // general DJ prompt consumed a large part of the small on-device context
        // before the actual drawing specification and lyrics were tokenized.
        const BOOL concertDrawingRequest = [prompt containsString:@"drawing:{paths:"];
        const char *systemText = concertDrawingRequest
            ? "You are NOVA. Follow the user's JSON schema exactly. Output only valid JSON, with no markdown or commentary. Never invent lyrics."
            : "You are NOVA, a music DJ in Spotify. Be concise and follow the requested format exactly. Recommend real released songs only. Do not claim to hear playback unless audio analysis is supplied. No markdown unless requested.";

        const char *userText = prompt.UTF8String;
        if (!userText) return;

        llama_chat_message messages[2] = {
            {"system", systemText},
            {"user", userText}
        };

        std::vector<char> formatted(8192);
        int32_t formattedLength = llama_chat_apply_template(
            templateText, messages, 2, true, formatted.data(), (int32_t)formatted.size());
        if (formattedLength < 0) return;
        if ((size_t)formattedLength > formatted.size()) {
            formatted.resize((size_t)formattedLength + 1);
            formattedLength = llama_chat_apply_template(
                templateText, messages, 2, true, formatted.data(), (int32_t)formatted.size());
            if (formattedLength < 0) return;
        }

        std::string input(formatted.data(), (size_t)formattedLength);
        const int32_t required = -llama_tokenize(
            vocab, input.c_str(), (int32_t)input.size(), nullptr, 0, true, true);
        if (required <= 0 || required >= (int32_t)llama_n_ctx(SGNOVAContext) - 8) return;

        std::vector<llama_token> promptTokens((size_t)required);
        const int32_t tokenCount = llama_tokenize(
            vocab, input.c_str(), (int32_t)input.size(),
            promptTokens.data(), (int32_t)promptTokens.size(), true, true);
        if (tokenCount <= 0) return;
        promptTokens.resize((size_t)tokenCount);

        const int32_t availableTokens = (int32_t)llama_n_ctx(SGNOVAContext) - tokenCount - 8;
        if (availableTokens <= 0) return;
        const int32_t generationLimit = (int32_t)std::min<NSInteger>(std::max<NSInteger>(1, maxTokens), std::min<int32_t>(768, availableTokens));

        llama_memory_clear(llama_get_memory(SGNOVAContext), true);
        llama_batch_ext *batch = llama_batch_ext_init(SGNOVAContext);
        if (!batch) return;

        llama_sampler *sampler = llama_sampler_chain_init(llama_sampler_chain_default_params());
        if (!sampler) {
            llama_batch_ext_free(batch);
            return;
        }
        llama_sampler_chain_add(sampler, llama_sampler_init_top_k(40));
        llama_sampler_chain_add(sampler, llama_sampler_init_top_p(0.90f, 1));
        llama_sampler_chain_add(sampler, llama_sampler_init_temp(0.72f));
        llama_sampler_chain_add(sampler, llama_sampler_init_dist((uint32_t)arc4random()));

        std::string output;
        bool success = true;
        const int32_t batchCapacity = (int32_t)llama_n_batch(SGNOVAContext);
        if (batchCapacity <= 0) {
            success = false;
        }

        // llama_batch_ext capacity is bounded by llama_n_batch(). Chat history
        // and playlist prompts can exceed that limit, so evaluate the prompt
        // in consecutive chunks instead of silently overflowing one batch.
        for (int32_t offset = 0; success && offset < tokenCount; ) {
            const int32_t chunkCount = std::min(batchCapacity, tokenCount - offset);
            if (!SGNOVABatchSetTokens(batch, promptTokens.data() + offset,
                                      chunkCount, batchCapacity, offset)) {
                success = false;
                break;
            }
            if (llama_process(SGNOVAContext, LLAMA_PROCESS_TYPE_DECODE, batch) != 0) {
                success = false;
                break;
            }
            offset += chunkCount;
        }

        llama_pos position = tokenCount;
        for (int32_t generated = 0; success && generated < generationLimit; ++generated) {
            const llama_token token = llama_sampler_sample(sampler, SGNOVAContext, -1);
            if (llama_vocab_is_eog(vocab, token)) break;

            // Sampling and accepting are separate llama.cpp operations. Without
            // accept(), sampler state (including repetition/history processors)
            // never advances between generated tokens.
            llama_sampler_accept(sampler, token);

            std::vector<char> piece(256);
            int32_t pieceLength = llama_token_to_piece(vocab, token, piece.data(),
                                                       (int32_t)piece.size(), 0, true);
            if (pieceLength < 0) {
                piece.resize((size_t)(-pieceLength));
                pieceLength = llama_token_to_piece(vocab, token, piece.data(),
                                                   (int32_t)piece.size(), 0, true);
            }
            if (pieceLength > 0) output.append(piece.data(), (size_t)pieceLength);

            if (!SGNOVABatchSetTokens(batch, &token, 1, batchCapacity, position++)) {
                success = false;
                break;
            }
            if (llama_process(SGNOVAContext, LLAMA_PROCESS_TYPE_DECODE, batch) != 0) {
                success = false;
                break;
            }
        }

        llama_sampler_free(sampler);
        llama_batch_ext_free(batch);

        if (success && !output.empty()) {
            NSString *generatedText = [[NSString alloc] initWithBytes:output.data()
                                                               length:output.size()
                                                             encoding:NSUTF8StringEncoding];
            result = [generatedText stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        }
    });
    return result;
}

BOOL SGNOVAEngineIsReady(void) {
    return SGNOVAReady;
}

BOOL SGNOVAEngineUnloadModel(void) {
    if (!SGNOVAEngineInitialize()) return NO;
    __block BOOL unloaded = NO;
    dispatch_sync(SGNOVAEngineQueue, ^{
        if (SGNOVAContext) {
            llama_free(SGNOVAContext);
            SGNOVAContext = NULL;
        }
        if (SGNOVAModel) {
            llama_model_free(SGNOVAModel);
            SGNOVAModel = NULL;
        }
        SGNOVAModelLoaded = NO;
        unloaded = YES;
    });
    return unloaded;
}

BOOL SGNOVAEngineIsModelLoaded(void) {
    return SGNOVAModelLoaded && SGNOVAModel != NULL && SGNOVAContext != NULL;
}
