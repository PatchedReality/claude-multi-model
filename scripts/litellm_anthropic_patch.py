"""Fix for LiteLLM's OpenAI->Anthropic streaming adapter dropping tool-call arguments.

Some providers (e.g. NVIDIA NIM) stream a tool call's name and its complete
arguments in a single chunk. LiteLLM's AnthropicStreamWrapper treats a chunk
that introduces a tool name as a block-start trigger and discards its delta,
assuming arguments arrive in later chunks - so the arguments are lost and
clients receive tool_use blocks with empty input.

Rather than patching the iterator's control flow, this wraps the incoming
OpenAI-format stream and splits any such combined chunk into a name-only chunk
followed by an arguments-only chunk, which the unmodified adapter handles
correctly. Imported by start_litellm_proxy in common-utils.sh before the proxy
starts. Verified against litellm 1.83.4.
"""

import copy

from litellm.llms.anthropic.experimental_pass_through.adapters.streaming_iterator import (
    AnthropicStreamWrapper,
)


def _needs_split(chunk):
    choices = getattr(chunk, "choices", None) or []
    for choice in choices:
        delta = getattr(choice, "delta", None)
        for tool in getattr(delta, "tool_calls", None) or []:
            fn = getattr(tool, "function", None)
            if fn is not None and getattr(fn, "name", None) and getattr(fn, "arguments", None):
                return True
    return False


def _split(chunk):
    name_chunk = copy.deepcopy(chunk)
    for choice in name_chunk.choices:
        choice.finish_reason = None
        for tool in choice.delta.tool_calls or []:
            if tool.function is not None:
                tool.function.arguments = None

    args_chunk = copy.deepcopy(chunk)
    for choice in args_chunk.choices:
        choice.finish_reason = None
        choice.delta.content = None
        for tool in choice.delta.tool_calls or []:
            if tool.function is not None:
                tool.function.name = None
            tool.id = None

    pieces = [name_chunk, args_chunk]

    # A finish_reason on the same chunk would turn the args chunk into a
    # message_delta and drop the arguments again, so it gets its own chunk.
    if any(getattr(c, "finish_reason", None) for c in chunk.choices):
        finish_chunk = copy.deepcopy(chunk)
        for choice in finish_chunk.choices:
            choice.delta.content = None
            choice.delta.tool_calls = None
        pieces.append(finish_chunk)

    return pieces


def _split_stream(stream):
    for chunk in stream:
        if _needs_split(chunk):
            yield from _split(chunk)
        else:
            yield chunk


async def _split_stream_async(stream):
    async for chunk in stream:
        if _needs_split(chunk):
            for piece in _split(chunk):
                yield piece
        else:
            yield chunk


_original_init = AnthropicStreamWrapper.__init__


def _patched_init(self, completion_stream, *args, **kwargs):
    if hasattr(completion_stream, "__aiter__"):
        completion_stream = _split_stream_async(completion_stream)
    elif hasattr(completion_stream, "__iter__"):
        completion_stream = _split_stream(completion_stream)
    _original_init(self, completion_stream, *args, **kwargs)


AnthropicStreamWrapper.__init__ = _patched_init
