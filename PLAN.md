# MoonBit OpenTelemetry Tracing MVP 设计

> 文档定位：README 面向使用者，本文档面向维护者，记录项目目标、分层设计、
> 关键取舍、测试策略与后续里程碑。文中的路径和包名按当前仓库结构书写；若
> 与源码或 README 不一致，以源码和 README 为准。

阅读指南：

| 你想做什么 | 先读 |
| --- | --- |
| 第一次了解项目 | 第 1、2、3 节：范围、分层与目录职责 |
| 修改 Context、传播或 SDK 行为 | 第 4、5 节 |
| 修改导出、重试、超时或 HTTP 埋点 | 第 6、7 节 |
| 提交改动或发起 PR | 第 8 节的检查清单与第 11 节验收标准 |
| 查找某个概念对应的源码 | 下方的“常见修改入口”和文末的“术语与缩写” |

常见修改入口：

| 任务 | 主要文件 |
| --- | --- |
| 新增或调整环境变量 | `sdk/env_parse.mbt` 及对应的配置读取处（如 `sdk/batch_config.mbt`、`sdk/span_limits.mbt`、`sdk/sampler.mbt`、`exporter/otlp/otlp_exporter.mbt`） |
| 修改 Context 或 baggage 语义 | `context/context.mbt`、`context/context_storage.mbt`、`propagation/baggage.mbt`、`propagation/context_propagation.mbt` |
| 修改 W3C `traceparent` / `tracestate` | `propagation/w3c_trace_context.mbt`、`propagation/tracestate.mbt` |
| 修改 span 记录、limits 或 processor | `sdk/span.mbt`、`sdk/span_limits.mbt`、`sdk/simple_span_processor.mbt`、`sdk/batch_span_processor.mbt`、`sdk/multi_span_processor.mbt` |
| 修改 tracer、scoped span 或父上下文推导 | `sdk/tracer.mbt`、`sdk/tracer_provider.mbt` |
| 修改 OTLP 编码、配置或响应解析 | `exporter/otlp/encoder.mbt`、`exporter/otlp/json_encoder.mbt`、`exporter/otlp/response_decoder.mbt`、`exporter/otlp/json_response_decoder.mbt`、`exporter/otlp/otlp_exporter.mbt` |
| 修改 async OTLP 传输（gzip、重试、`Retry-After`） | `exporter/otlp_async/client.mbt` 及同目录测试 |
| 修改 async setup、flush 或 spawn | `async_runtime/runtime.mbt`、`async_runtime/exporter.mbt` |
| 修改 HTTP 埋点 | `instrumentation/async_http_client/`、`instrumentation/async_http_server/`、`instrumentation/http_header_capture/` |
| 调整 HTTP 主机、URL 或 header 名称校验 | `internal/http_common/http_common.mbt`；需要兼容入口的埋点包在 `shared_helpers.mbt` 保留私有包装 |
| 调整 lossy UTF-8 编码或 UTF-16 surrogate 清理 | `internal/text/text.mbt` |
| 更新用户文档或维护说明 | `README.md`、`PLAN.md`、`sdk/readme_usage_test.mbt`、`readme_documented_usage_test.mbt` |

## 目录

- [1. 目标与范围](#1-目标与范围)
- [2. 分层架构](#2-分层架构)
- [3. 目录结构](#3-目录结构)
- [4. Context 与传播](#4-context-与传播)
  - [4.1 不可变 Context](#41-不可变-context)
  - [4.2 跨任务传播](#42-跨任务传播)
  - [4.3 W3C Trace Context 与 Baggage](#43-w3c-trace-context-与-baggage)
- [5. SDK 设计](#5-sdk-设计)
  - [5.1 SpanContext 与 ID](#51-spancontext-与-id)
  - [5.2 采样](#52-采样)
  - [5.3 记录型 span](#53-记录型-span)
  - [5.4 Processor](#54-processor)
  - [5.5 全局 provider 与 setup](#55-全局-provider-与-setup)
  - [5.6 并发、重入与关闭](#56-并发重入与关闭)
- [6. OTLP/HTTP 导出](#6-otlphttp-导出)
  - [6.1 编码与响应](#61-编码与响应)
  - [6.2 配置](#62-配置)
  - [6.3 请求、重试与超时](#63-请求重试与超时)
  - [6.4 生命周期](#64-生命周期)
  - [6.5 同步与异步 exporter 对比](#65-同步与异步-exporter-对比)
- [7. HTTP 埋点](#7-http-埋点)
  - [7.1 服务端 span](#71-服务端-span)
  - [7.2 客户端 span](#72-客户端-span)
  - [7.3 URL 脱敏与 header 捕获](#73-url-脱敏与-header-捕获)
- [8. 测试与 CI](#8-测试与-ci)
- [9. 里程碑](#9-里程碑)
- [10. 风险与取舍](#10-风险与取舍)
- [11. 验收标准](#11-验收标准)
- [12. 术语与缩写](#12-术语与缩写)

## 1. 目标与范围

本项目提供一个可集成、可测试、尽量贴近 OpenTelemetry 规范的 **Tracing
MVP**，重点覆盖一条完整的链路：业务代码创建 span，SDK 采样与处理，W3C
上下文传播，OTLP/HTTP 导出，以及 `moonbitlang/async/http` 的自动埋点。

- **模块与入口**：模块名为 `183600/moonotel`，根包作为 facade，使用
  `@moonotel` 导入。
- **协议范围**：Tracing；使用 W3C Trace Context 与 Baggage 传播，使用
  OTLP/HTTP 导出 protobuf 或 JSON。
- **运行目标**：纯 API、Context、Propagation、SDK 和同步 OTLP 编码器面向
  所有目标；真实 HTTP 传输、async runtime 和 HTTP 埋点面向 native+wasm。
- **集成方式**：既可以直接使用 SDK，也可以通过 facade 的 `setup` 或
  `@async_runtime.setup` 完成一次性初始化。

非目标：

- 不实现完整的 Metrics、Logs SDK；
- 不实现 gRPC 传输；
- 不尝试拦截用户直接调用的任意 `TaskGroup::spawn_bg`；
- 不追求与所有语言 SDK 的 `TraceIdRatioBased` 逐位一致。

## 2. 分层架构

| 层 | 包 | 职责 |
| --- | --- | --- |
| API | `api/` | `SpanContext`、`SpanKind`、`StatusCode` 等纯数据与校验 |
| Internal | `internal/text/` | lossy UTF-8 编码与 UTF-16 surrogate 清理等共享文本 helper |
| Internal | `internal/http_common/` | HTTP authority、URL 片段与 header 校验等共享 helper |
| Context | `context/` | 不可变 `Context`、baggage、当前上下文存储 |
| Propagation | `propagation/` | W3C `traceparent` / `tracestate`、`baggage`、carrier 与全局 propagator |
| SDK | `sdk/` | provider、tracer、span、采样、ID 生成、processor、resource、环境配置 |
| Async runtime | `async_runtime/` | 后台 flush、context-aware spawn、异步 OTLP `setup` |
| Export | `exporter/otlp/` | OTLP 编码、响应解析、可注入 transport 的同步导出 |
| Export | `exporter/otlp_async/` | 基于 `moonbitlang/async/http` 的生产传输、重试、超时、gzip |
| Instrumentation | `instrumentation/async_http_server/` | 服务端 `run_server` 包装与请求 span |
| Instrumentation | `instrumentation/async_http_client/` | 客户端请求 helper 与请求 span |
| Instrumentation | `instrumentation/http_header_capture/` | 请求/响应 header 捕获与脱敏 |
| Facade | 根包 `otel.mbt` | 常用类型 re-export、全局 provider、`setup` |

核心概念：

| 概念 | 主要类型 / 入口 | 说明 |
| --- | --- | --- |
| Trace / Span ID | `@api.SpanContext` | 不可变 ID 视图；创建子 span、注入与导出时都会重新校验 |
| Context | `@context.Context` | 不可变上下文链，携带当前 span 与 baggage |
| Tracer | `@sdk.Tracer` | 从当前或显式 `Context` 创建 span，并应用采样与 span limits |
| Sampler | `@sdk.Sampler` | 对每个新 span 返回 DROP、RECORD_ONLY 或 RECORD_AND_SAMPLE |
| SpanData | `@sdk.SpanData` | 已结束 span 的快照，是 processor 与 exporter 的输入 |
| SpanProcessor | `@sdk.SpanProcessor` | 接收 span 生命周期事件，决定立即导出或批量排队 |
| SpanExporter | `@sdk.SpanExporter` | 将一批 `SpanData` 编码并发送到后端 |
| Propagator | `@propagation.TextMapPropagator` | 在 carrier 与 `SpanContext` / baggage 之间注入和提取 W3C 字段 |
| Resource | `@sdk.Resource` | 描述服务身份与部署环境的不可变属性集合 |

一条 span 的主链路：

```text
业务代码 / HTTP 埋点
        │
        ▼
Tracer / Span（SDK：采样、limits、processor）
        │
        ▼
SpanExporter ── OTLP 编码（protobuf / JSON）── Transport（注入函数或 async HTTP）
        │
        ▼
Collector / backend
```

设计约束：

- API 层不引入网络或异步依赖，便于在任意目标上复用。
- Context 与 SDK 解耦；SDK 只消费 `Context` 提供的当前 span 与 baggage。
- Exporter 与传输分离。同步 exporter 接受注入的 `Transport`，便于测试和替换；
  异步 exporter 单独承载真实网络行为。
- Instrumentation 只依赖公开 API/SDK，不把 HTTP 细节反向带进核心包。
- 平台相关能力集中在 `async_runtime`、`exporter/otlp_async` 和 HTTP 埋点包中。

依赖方向（箭头由依赖方指向被依赖方，反向依赖不允许；下表只列生产依赖，
测试与白盒测试可以额外引入其他包）：

```text
internal/text       -> core/encoding/utf8
internal/http_common -> core/string
api
context             -> api
propagation         -> api, context, internal/text
sdk                 -> api, context, internal/text
exporter/otlp       -> api, sdk, internal/http_common, internal/text
exporter/otlp_async -> sdk, exporter/otlp
async_runtime       -> context, sdk, exporter/otlp, exporter/otlp_async
instrumentation/*   -> api, context, propagation, sdk, instrumentation/http_header_capture,
                       internal/http_common, internal/text
根包 facade         -> 上述核心包
```

这条方向保证核心类型可以在没有网络、没有 async runtime 的目标上编译；
需要平台能力的包集中在上层，测试替身也只需要替换最外层的 transport。

目标矩阵（默认目标为 wasm）：

| 包组 | wasm（默认） | wasm-gc | native | 说明 |
| --- | --- | --- | --- | --- |
| `api`、`context`、`propagation`、`sdk`、`exporter/otlp`、根包 | 编译并测试 | 编译并测试 | 编译并测试 | 无 I/O 核心与同步导出 |
| `exporter/otlp_async`、`async_runtime` | 编译并测试 | 不支持 | 编译并测试 | 真实网络与异步调度 |
| `instrumentation/*` | 编译并测试 | 不支持 | 编译并测试 | 依赖 `moonbitlang/async/http` |

`moon check` / `moon test` 验证默认的 wasm 目标；涉及 native+wasm 包时还必须
运行 `moon check --target native` / `moon test --target native`，以覆盖 native
后端。`wasm-gc` 后端不支持这些包。

关键设计决策：

| 决策 | 理由 | 影响 |
| --- | --- | --- |
| 核心包不引入 I/O 与 async 依赖 | 保证任意目标可编译，测试不需要网络 | 真实传输集中在 `otlp_async` 与埋点包 |
| 同步与异步 exporter 分离 | 测试替身保持简单，生产路径独立演进 | 两者共享编码与配置，但不共享传输实现 |
| `Context` 不可变且以显式传递为主 | 避免隐式全局状态影响并发任务 | ambient 存储只是单流默认值，可替换 |
| batch 队列有界并覆盖最旧 span | 保证调用方延迟与内存可预测 | 溢出计入 `dropped_spans()`，不阻塞业务 |
| OTLP 编码器在仓库内实现 | 避免生成器成为安装依赖 | 需要配套编码、解码与不变量测试 |
| 传播解析严格按 W3C 校验 | 防止畸形 header 污染 trace | 非法输入被忽略或回退为新 root |

## 3. 目录结构

下面的树只展开关键源码、示例和工程文件；测试文件与被测包放在同一目录，未逐一
列出。

```text
183600/moonotel/
  moon.mod
  moon.pkg
  README.md                    # 使用文档
  PLAN.md                      # 本文档：设计、维护与验收说明
  LICENSE
  .github/workflows/ci.yml     # 默认/native 检查与 hygiene
  otel.mbt                     # facade、setup、全局 provider
  internal/
    http_common/
      http_common.mbt          # 共享 HTTP 主机/URL/header 校验
    text/
      text.mbt                 # 共享 lossy UTF-8 与 UTF-16 清理
  api/
    span_context.mbt
    span_kind.mbt
    status.mbt
  context/
    context.mbt                # 不可变 Context 与 baggage
    context_storage.mbt        # 当前上下文存储
  propagation/
    w3c_trace_context.mbt
    tracestate.mbt
    baggage.mbt
    text_map_carrier.mbt
    propagator.mbt
    context_propagation.mbt
  sdk/
    tracer_provider.mbt
    tracer.mbt
    span.mbt
    sampler.mbt
    id_generator.mbt
    span_limits.mbt
    span_processor.mbt
    simple_span_processor.mbt
    batch_span_processor.mbt
    batch_config.mbt
    multi_span_processor.mbt
    console_exporter.mbt
    in_memory_exporter.mbt
    span_context_checks.mbt
    url_query_redaction.mbt
    resource.mbt
    semconv.mbt
    env_parse.mbt
  async_runtime/
    runtime.mbt                # spawn、flush loop、异步 setup
    exporter.mbt
  exporter/
    otlp/
      otlp_exporter.mbt        # 配置、重试、transport 抽象
      encoder.mbt              # protobuf 编码
      json_encoder.mbt
      response_decoder.mbt
      json_response_decoder.mbt
      protobuf_writer.mbt
      utf8_encode.mbt
      span_id_checks.mbt
    otlp_async/
      client.mbt               # 真实 HTTP 传输、Retry-After、gzip
  instrumentation/
    async_http_server/
    async_http_client/
    http_header_capture/
  examples/
    demo_server/
    demo_client/
    demo_otlp/
  scripts/
    check-hygiene.sh
```

每个 package 自带 `moon.pkg`，测试文件与被测包放在同一目录。示例与测试不是
公开 API 的一部分，但需要在 CI 中持续编译和运行。

## 4. Context 与传播

### 4.1 不可变 Context

`Context` 是一条不可变链，保存父链、当前 `SpanContext` 以及 baggage 更新。
所有修改操作返回新的 `Context`，已有引用不会看到后续变化。显式传递
`Context` 永远是最可靠的传播方式。

```moonbit
let root = @context.Context::root()
let parent = root.with_span(span.context())
@context.with_context(parent, fn() {
  // 这里创建的 span 默认以 parent 为父
})
```

ambient 上下文默认存放在一个进程级槽位中，适合同步单流代码。并发任务如果
交错执行 `attach` / `detach`，必须显式传递 `Context`，或通过
`@context.set_context_storage` 安装与运行时匹配的存储实现。

`attach` 返回旧上下文，`detach` 恢复它；`with_context` 在作用域结束时自动
恢复。SDK 的 `start_span_with_context` 会从传入的 `Context` 或当前上下文
推导父 span。

Baggage 语义：

- 空更新（`with_baggage(Map([]))` 或 `without_baggage()`）隐藏外层上下文中的
  全部值，同时保留之后新增的值；
- 空名称按 OpenTelemetry Baggage API 的要求忽略；
- 一次非空更新如果名称全部无效，则上下文保持不变；
- `with_baggage_entries` 保留成员的输入顺序；重复 key 以最后一次出现为准，
  并保留该次出现的位置；
- W3C baggage 属性通过 `BaggageEntry` 携带，与传播包中的 header 类型区分。

### 4.2 跨任务传播

`async_runtime` 提供 `spawn`、`spawn_bg` 和 `spawn_flush_loop`：前两者在子
任务入口安装捕获的 `Context`，退出时恢复；后者周期性调用 batch processor 的
`tick()`，并在任务组退出时 `force_flush()`。这套机制只覆盖通过 helper
创建的任务，不拦截任意 `TaskGroup::spawn_bg` 调用。默认存储仍是进程级槽位，
helper 不会让 ambient 上下文变成 coroutine-local；交错执行的任务如果读取
ambient 上下文，仍需显式传递 `Context` 或安装 task-aware backend。

### 4.3 W3C Trace Context 与 Baggage

- header 名称大小写不敏感；重复的 `tracestate` / `baggage` 按 HTTP 字段规则
  合并；重复的 `traceparent` 视为歧义并忽略。
- `traceparent` 按规范校验版本、长度、全零 ID 与字段；版本号始终要求小写
  hex，version `00` 的 ID 与 flags 也要求小写，未来版本的 ID 与 flags 接受
  大小写混合。
- 随机 trace ID 生成器设置 W3C Level 2 random 标志，子 span 继承父标志。
- `tracestate` 保持 512 字符以内的推荐上限，超限时按整项丢弃，先删超过
  128 字符的项，再从右侧删除。
- 复用 carrier 时，如果新上下文没有有效 span 或可见 baggage，注入逻辑会清除
  旧的对应 header，避免旧 trace 或旧 baggage 泄漏。
- baggage 解析与格式化限制为 64 个成员和 8192 字节，超出部分整项丢弃；
  属性顺序与重复属性 key 原样保留。
- `TextMapPropagator::fields()` 返回该 propagator 可能读写的 header 名称；复合
  propagator 按成员顺序合并并忽略大小写去重，内置实现分别返回
  `traceparent` / `tracestate` 与 `baggage`。自定义 propagator 未覆盖时返回空列表。

## 5. SDK 设计

### 5.1 SpanContext 与 ID

`SpanContext` 在构造时记录有效性。ID 视图按只读契约暴露；如果底层数组被外部
缩短或清零，消费方会把上下文视为无效：

- 创建子 span 时改为新 root；
- 无属性的 link 被丢弃，有属性或 tracestate 的 link 保留；
- 不写出全零 `traceparent`；
- 复制型访问器和 hex 访问器把异常长度的 ID 显示为全零 ID。

OTLP 编码器在导出时再次检查 live ID，避免把已失效的 span 序列化成畸形
`traceId` / `spanId`。

### 5.2 采样

SDK 提供 `always_on`、`always_off`、`record_only`、`trace_id_ratio_based`
与 `parent_based(root)`。默认策略是 `parent_based(always_on)`。

- 采样决策分为 `DROP`、`RECORD_ONLY`、`RECORD_AND_SAMPLE`。
- ratio sampler 使用 trace ID 最右侧 8 字节做确定性阈值比较，避免时间戳等
  前缀影响结果。
- `TraceIdRatioBased` 的具体算法并非规范统一，跨语言不保证逐位一致。
- `always_record(root)` 将原本会 DROP 的 span 提升为 RECORD_ONLY，让本地
  processor 仍能看到数据，但不向外导出。
- `Sampler::with_shutdown` 注册清理回调；provider shutdown 调用一次，
  `parent_based` 与 `always_record` 转发给被委托的 sampler；已关闭的 sampler
  后续采样请求返回 DROP。

### 5.3 记录型 span

`SpanSdk` 负责属性、事件、link、状态和异常记录：

- 空属性键直接忽略，不计入 dropped 计数，且 sampler 的 `SamplingParameters`
  属性与 link 属性中也不会出现空键；
- sampler 返回的 annotations 在显式 attributes 之后写入：重复 key 由显式
  属性覆盖，属性数量受限时 annotations 不会挤掉显式属性；
- 属性、事件、link 数量与属性值长度受 `SpanLimits` 约束；环境变量中的
  `-1` 表示不限制，其他负值按无效值回退到默认值或 generic fallback；
- 超出限制时增加对应的 dropped 计数；
- `end()` 之后访问器仍返回快照；
- HTTP 埋点和 `Tracer::with_span` 使用统一的异常记录语义：`exception` 事件、
  `error.type` 属性与 `Error` 状态；已经设置为 `Ok` 的状态不会被覆盖；
- 按 Trace API 规则，描述只在 `Error` 时写出；`Ok`/`Unset` 携带的描述会被
  OTLP 编码器忽略，`Unset` 状态整体省略；
- `SpanSdk::wrap_context(sc)` 按 Trace API 将现有 `SpanContext` 包装为
  非记录型 span：保留 context（含 remote、采样标志与 tracestate），丢弃所有
  修改，永不导出或通知 processor；无效 context 包装为空 span。

### 5.4 Processor

`SpanProcessor` 定义 `on_start`、`on_ending`、`on_end`、`shutdown`、
`force_flush`、`drain_before_shutdown` 生命周期。`on_ending` 在 end 时间戳确定
后、span 冻结前按注册顺序同步调用，此时仍可修改 span；所有 `on_ending` 都先于
任何 `on_end`，重入 `end` 会被忽略，默认实现为空。

内置 processor：

- `SimpleSpanProcessor` 在 span end 时立即导出，适合示例和测试。
- `BatchSpanProcessor` 使用有界队列；`on_end` 只入队，导出失败单独计数。
- `MultiSpanProcessor` 把生命周期事件转发给互不重复的子 processor；
  `with_processor` 返回的副本与原对象共享每个子项的 shutdown/drain 状态，
  副本之间可安全地重入 flush 和 shutdown，协调规则见 5.6。

共同行为：

- `force_flush` 会完成自身或子 processor 的排队数据导出，并最终调用
  `SpanExporter::force_flush`；exporter 无内部缓冲时可使用默认空实现。
- 有效导出批大小不超过队列大小，因此同步 processor 通常在批次满时立即导出。
- 队列溢出是防御路径：覆盖最旧的 span 并计入 `dropped_spans()`。
- 同步导出发生在结束 span 的线程或 `tick()` 的调用者上；异步场景由
  `async_runtime` 的后台 flush 循环承担。
- 定时 flush 依赖 `tick()` 或 span 完成触发，安静的应用需要主动调用
  `tick()`，或使用 async runtime helper。

`TracerProviderSdk` 管理 processor 列表和每个 processor 的 shutdown 状态。
provider 的 `with_*` 方法返回副本，避免修改已共享的 provider。关闭 provider
时先 drain batch processor，再关闭 exporter，保证正在结束的 span 不丢失。

### 5.5 全局 provider 与 setup

facade 提供进程级 provider 的安装、获取、强制 flush 和关闭。`setup` 负责从
环境与显式参数构造 resource、sampler、span limits、ID generator、exporter 与
processor：

- 选择 OTLP 但未提供 transport 时，回退到 console exporter（除非已选择
  console），避免 span 静默丢失；
- 选择 `none` 时不安装 exporter；
- `OTEL_TRACES_EXPORTER` 中的未知名称被忽略；列表全部为未知名称时按未设置
  处理，使用默认 `otlp`；已识别但未实现的 `zipkin`、`logging`、`otlp/stdout`
  视为有效请求，但不安装 exporter，也不回退到 `otlp`；
- `OTEL_SDK_DISABLED=true` 时不创建 exporter 或 processor，因为 provider 不会
  记录 span；
- 显式 headers 按名称大小写不敏感地覆盖环境 headers，其余环境 headers 保留；
- `id_generator=` 替换默认的随机 trace/span ID 生成器；自定义生成器可通过
  `trace_id_is_random=true` 声明生成的 trace ID 满足 W3C Level 2 随机性要求；
- `setup` 默认把 provider 安装为全局 provider；`install_global=false` 只返回
  私有 provider，不改变已有的全局 provider；
- `@async_runtime.setup` 接受同一组覆盖项，并把导出任务与 flush 绑定到传入的
  task group。

### 5.6 并发、重入与关闭

provider、processor 和 exporter 都可能在回调内部被再次调用，例如 exporter
在 `export_spans` 中触发 provider shutdown。实现按以下顺序处理这类重入：

| 场景 | 行为 |
| --- | --- |
| `with_*` 修改 provider | 返回副本，不修改已共享的 provider |
| provider 副本共享 processor | processor 的 shutdown 标记共享，副本新增的 processor 仍有独立状态 |
| `force_flush` 重入 | 同一 processor 集只由外层执行；副本只补刷自己新增的 processor |
| shutdown 重入 | 外层 drain 拥有队列；直接 drain 结束后执行后到的 shutdown；provider drain 由 provider 的后续 shutdown 关闭，避免提前关闭共享 exporter |
| processor 正在直接 drain | provider 注册完成回调，等 drain 结束再关闭其余 processor |
| shutdown 开始后 span 结束 | 不再向 processor 派发 `on_start` / `on_ending` / `on_end` |

导出器是单次使用的 sink：关闭后不再接受批次。provider 关闭时先 drain 所有
batch processor，再关闭 exporter，因此共享同一 exporter 的 processor 不会因为
关闭顺序而丢失已接受的 span。

## 6. OTLP/HTTP 导出

### 6.1 编码与响应

OTLP 编码器为 protobuf 和 JSON 各自实现，响应解析器分别处理二进制和 JSON
响应。

- 编码时按 resource、scope、span 分组：resource 身份包含 attributes 与
  schema URL，scope 身份包含 name、version、schema URL 与 attributes。
- resource 与 scope 的 schema URL 分别写入 `ResourceSpans.schema_url` 与
  `ScopeSpans.schema_url`；span 写入 ID、时间、属性、事件、link、状态和 flags。
- JSON 响应解析支持 `partial_success`。
- 导出前的 live ID 校验会跳过结构已损坏的 span，link 只丢弃损坏的 ID 字段。

### 6.2 配置

- `OTEL_EXPORTER_OTLP_ENDPOINT` 作为 base URL，自动追加 `/v1/traces`；
  已包含 `/v1/traces` 的值不再重复追加。
- `OTEL_EXPORTER_OTLP_TRACES_ENDPOINT` 优先级更高；其值原样使用，但没有 path
  部分时按 OTLP/HTTP 规范发送到根路径 `/`。
- `OTEL_EXPORTER_OTLP_PROTOCOL` 支持 `http/protobuf` 与 `http/json`。
- `OTEL_EXPORTER_OTLP_COMPRESSION` 支持 `none` 与 `gzip`；同步 exporter 拒绝
  gzip，异步 exporter 实现压缩。
- headers、timeout、service name 以及 signal-specific 变量按 OpenTelemetry
  约定读取，signal-specific 变量优先。
- 程序化配置与直接组装公开字段的配置使用同一套归一化逻辑：空白 endpoint 视为
  未设置；空白 protocol/compression 回退到 `http/protobuf` / `none`；负数
  timeout 回退到 10s，负数 retries 归零；timeout 为 0 表示不设超时。
- `OtlpHttpConfig::with_endpoint_override` 与 `with_headers` 返回新配置：前者
  在非空时替换 base endpoint 并清除 `traces_endpoint`，后者按名称大小写不敏感
  地合并 headers。

解析与归一化规则：

| 输入 | 规则 |
| --- | --- |
| endpoint / `traces_endpoint` | 去掉首尾空白；空值视为未设置；缺省 base URL 为 `http://localhost:4318` |
| protocol / compression | 去空白并转小写；未知值忽略并回退到 generic 变量或默认值；`grpc` 被识别但在导出时拒绝 |
| timeout | 非负十进制毫秒；`0` 表示不设超时；非法或负值回退到下一个来源 |
| headers | 逗号分隔的 `key=value`；值支持 `%XX` 解码；非法名称或值整项丢弃；同名按大小写不敏感覆盖 |
| 大小限制 | 非正值选择对应方向的默认上限；请求上限在 gzip 前检查 |

配置来源按以下顺序生效（从高到低）：

| 优先级 | 来源 | 典型写法 | 行为 |
| --- | --- | --- | --- |
| 1 | 显式参数 | `setup(endpoint=..., headers=...)` | 覆盖环境值；空白 endpoint 视为未设置 |
| 2 | signal-specific 环境变量 | `OTEL_EXPORTER_OTLP_TRACES_*` | 覆盖对应的通用变量 |
| 3 | 通用环境变量 | `OTEL_EXPORTER_OTLP_*` | 提供 endpoint、headers、protocol、compression、timeout |
| 4 | 内置默认值 | `http://localhost:4318`、`http/protobuf`、`none`、10s | 仅在上述来源都未提供有效值时使用 |

显式 `headers` 与环境 headers 合并而不是整体替换：同名 header 按大小写不敏感
覆盖，其余环境 header 保留。显式非空 `endpoint` 会同时清除环境中的
`traces_endpoint`，确保请求发送到调用方指定的 base URL。

例如，下面的配置会把空白 endpoint、负 timeout 和负 retries 归一化为默认值：

```moonbit
let config = @otlp.OtlpHttpConfig::new(
  endpoint="  ",
  timeout_millis=-1,
  max_retries=-1,
)
// endpoint -> http://localhost:4318
// timeout_millis -> 10000
// max_retries -> 0
```

### 6.3 请求、重试与超时

- 请求设置 `Content-Type`、`Accept` 和默认 `User-Agent`；用户提供的
  `User-Agent` 优先。
- header 在发送前校验名称和值；`Content-Length`、`Transfer-Encoding` 和
  `Accept-Encoding` 等传输层 header 不从配置转发，响应压缩由传输层负责。
- 任意 2xx 响应都视为成功且不重试；只有 HTTP 200 携带 OTLP 响应体，其余
  2xx 不解析响应体。拒绝 span 的 `partial_success` 作为导出失败上报，仅带
  warning（rejected 为 0 且 message 非空）的 `partial_success` 视为成功。
- 可重试状态码为 408/429/502/503/504；其余 4xx/5xx 均为永久失败。
  传输失败同样可重试。
- 异步 exporter 支持 `Retry-After`（delta-seconds、HTTP-date、RFC 850、
  asctime，最多 60 秒），否则使用带 jitter 的指数退避（100ms 起，翻倍至
  5 秒上限）。
- 异步 timeout 是覆盖所有尝试和等待的总预算；同步 exporter 由注入的
  transport 负责 deadline。
- 默认请求体上限为 64 MiB、响应体上限为 4 MiB；exporter 构造/导出函数与响应
  解码器可通过可选参数覆盖，非正值使用默认值，请求上限在 gzip 压缩前检查；
  异步 exporter 在读取响应时即执行上限，并在 gzip 解压后按解压大小判断；
  同步与异步 exporter 对 HTTP 200 与错误响应执行同一上限，超限不再按状态码
  重试；其他 2xx 成功响应不读取也不解析响应体，因此不受响应体上限约束。

### 6.4 生命周期

exporter 是单次使用的 sink。`OtlpHttpExporter` 在 `shutdown()` 后拒绝所有批次
（包括空批次）；异步 span exporter 关闭队列。异步 span exporter 的队列以 batch
为单位（默认 256，可用 `max_queue_size` 调整），队列满时丢弃最旧 batch 并计入
`dropped_batches()`，发送失败计入 `export_failures()`。shutdown 开始后不再派发
`on_start` / `on_ending` / `on_end`，包括在回调内部触发 shutdown 的重入场景。

### 6.5 同步与异步 exporter 对比

两个 exporter 复用同一套 OTLP 编码器，遵循相同的配置语义和大小限制，差别集中在
传输与调度：

| 能力 | `exporter/otlp` | `exporter/otlp_async` |
| --- | --- | --- |
| 传输 | 注入的 `Transport` 函数 | `moonbitlang/async/http` |
| 目标 | 所有目标 | native+wasm |
| gzip | 拒绝，避免 body 与 header 不一致 | 支持，压缩在大小检查之后 |
| 超时 | 由注入的 transport 负责 | 覆盖所有尝试与等待的总预算 |
| 重试等待 | 注入的 `RetryWait` | `Retry-After` + 带 jitter 的指数退避 |
| 响应 header | `TransportResponse` 不暴露 | 可读取 `Retry-After` |
| 适用场景 | 测试替身、自定义同步客户端 | 生产环境的异步服务 |

同步路径保持最小依赖，便于在任意目标上单测；生产路径只把真实网络行为放进
`otlp_async`，避免核心 API 和 SDK 被迫引入 async 依赖。

## 7. HTTP 埋点

HTTP 埋点面向 native+wasm；默认 wasm 目标会编译并执行相关函数体，wasm-gc
后端不支持这些包。没有 tracer 时，wrapper 直接转发请求，不改变调用方行为。

### 7.1 服务端 span

服务端 `run_server` 为每个请求提取父上下文，创建 `Server` span，记录方法、路径、
查询串、服务端地址、客户端地址、网络对端地址等属性，并在 handler 执行期间安装
上下文。

请求处理：

- `set_route` 更新 `http.route` 与 span 名称。
- `respond` 记录状态码并把 5xx 标为 `Error`。
- handler 异常记录后重新抛出。
- `start_span` 显式以该请求 span 为父，适配并发连接。

转发头：

- 服务端地址优先采用 `Forwarded#host` / `X-Forwarded-Host`；`url.scheme`
  优先采用 `Forwarded#proto` / `X-Forwarded-Proto`，解析失败时回退到绝对
  形式请求目标的 scheme，否则为 `http`。
- `client.address` / `client.port` 优先采用 `Forwarded#for` /
  `X-Forwarded-For` 中的 IP 字面量，`network.peer.*` 始终描述直接 TCP 对端。
- 带 `for` 的 `Forwarded` 若值非法，会抑制 `X-Forwarded-For` 并回退到直接
  TCP 对端；`Forwarded` 缺少 `for` 时才允许回退到 `X-Forwarded-For`。
- 非法的 `Forwarded#host` / `Forwarded#proto` 则忽略并回退到对应的
  `X-Forwarded-*` 或请求目标。

这些头可被客户端伪造，部署方应确保代理覆盖或清理它们。

### 7.2 客户端 span

客户端 helper 创建 `Client` span，注入当前 trace context 与 baggage，记录方法、
URL、服务端地址/端口和响应状态，并把 4xx/5xx 标为 `Error`。只有带显式 scheme
和 authority 的 URL 才贡献 `server.address` / `server.port`。

### 7.3 URL 脱敏与 header 捕获

URL 属性的 userinfo 会替换为语义约定推荐的 `REDACTED:REDACTED@`，并对 HTTP
语义约定列出的敏感查询参数做值脱敏。底层 transport 无法使用 URI userinfo，
因此客户端在连接前将其完全移除，不把 URL 中的凭据转换成 `Authorization`
header。

header 捕获默认关闭，按方向分别通过以下变量开启：

- `OTEL_INSTRUMENTATION_HTTP_CAPTURE_HEADERS_SERVER_REQUEST`
- `OTEL_INSTRUMENTATION_HTTP_CAPTURE_HEADERS_SERVER_RESPONSE`
- `OTEL_INSTRUMENTATION_HTTP_CAPTURE_HEADERS_CLIENT_REQUEST`
- `OTEL_INSTRUMENTATION_HTTP_CAPTURE_HEADERS_CLIENT_RESPONSE`

每个变量都是逗号分隔的 header 名称，`*` 捕获全部；名称按大小写不敏感匹配。
捕获值可再通过 `OTEL_INSTRUMENTATION_HTTP_CAPTURE_HEADERS_SANITIZE_FIELDS`
替换为 `[REDACTED]`。通配符会扩大捕获范围，使用前应确认 `Authorization`、
`Cookie` 等值是否可以记录或已经脱敏。

## 8. 测试与 CI

测试分层：

| 层级 | 位置 | 关注点 |
| --- | --- | --- |
| 单元测试 | 每个 package 内的 `*_test.mbt` | 正常路径、边界、错误输入与环境变量隔离 |
| 白盒测试 | 依赖内部实现的 `*_wbtest.mbt` | 私有 helper、编码细节与队列不变量 |
| 不变量/fuzz 测试 | 根包 `fuzz_invariants_test.mbt`、`exporter/otlp/*_fuzz_test.mbt` | fuzz/invariant 输入与输出约束 |
| facade 完整性 | 根包 `facade_*_test.mbt`、`setup_*_test.mbt` | re-export、setup、propagator、sampler 与 resource |
| 文档示例 | `sdk/readme_usage_test.mbt`、`readme_documented_usage_test.mbt` | README 的 Getting started、resource detector 与 annotating sampler 示例可编译并产生预期结果 |

手动验证示例（需要 native 目标）：

```sh
moon run examples/demo_server --target native
moon run examples/demo_client --target native
moon run examples/demo_otlp --target native
```

`demo_client` 依赖先启动的 `demo_server`；`demo_otlp` 需要可用的 OTLP/HTTP
collector，默认地址为 `http://localhost:4318`。

提交前运行：

```sh
moon fmt --check
moon check
moon test
moon check --target native
moon test --target native
bash scripts/check-hygiene.sh
```

按改动范围选择最低检查集：

| 改动范围 | 至少运行 |
| --- | --- |
| 任意源码或文档 | `moon check`、`moon test` |
| `async_runtime`、`exporter/otlp_async`、`instrumentation/*`、`examples/*` | 追加 `moon check --target native`、`moon test --target native` |
| 提交或发起 PR 前 | 上述全部，再加 `bash scripts/check-hygiene.sh` |

CI 同时运行默认与 native 目标，确保 async 埋点和 exporter 不只是被声明，而是
真正编译和测试过；`moon fmt --check` 阻止未格式化代码进入仓库。hygiene 脚本
阻止临时探针文件与脚手架占位符进入仓库。

文档同步清单：

- 公开类型、函数或默认值变化：更新 README 对应章节与本文档第 5、6 节。
- 环境变量变化：更新 README 的配置表和本文档 6.2。
- 目标支持变化：更新 README 的 Packages 表，同步相关 `moon.pkg` 的
  `supported_targets`，并更新本文档第 2 节的目标矩阵与依赖方向。
- 新增、删除或移动包/源文件：同步本文档第 2 节分层表与第 3 节目录树。
- 用户可见示例变化：同步 `sdk/readme_usage_test.mbt`、
  `readme_documented_usage_test.mbt` 或新增可编译测试；关键示例（尤其是
  Getting started）必须保持可编译。
- README 面向使用者，优先给出可执行步骤、默认值与可复制示例；实现细节和
  维护约定留在本文档。
- 行为变化：先补回归测试，再更新文档。

新增或修改环境变量时，按以下顺序处理：

1. 在 `sdk/env_parse.mbt` 或对应配置模块解析，并明确缺省值、非法值和边界值；
2. 在 README 的配置表与相关章节记录默认值、优先级和 signal-specific 覆盖关系；
3. 在本文档 6.2 或对应设计章节补充语义；
4. 添加隔离环境变量的测试，覆盖未设置、非法值、大小写和优先级。

测试编写约定：

- 新增行为先补测试，再同步 README 与本文档；公开 API、环境变量和默认值以
  源码和 README 为准。
- 读取环境变量的测试必须恢复原值，避免测试顺序影响结果。
- 涉及 native+wasm 包时同时检查默认 wasm 目标与 `--target native`；`wasm-gc`
  后端不支持这些包。
- 临时脚本和探针写到 `/tmp`，不要提交带 `zz_`、`tmp_`、`scratch`、`dbg` 或
  `probe` 前缀的文件。
- 把私有辅助函数迁移到 `internal/*` 共享包时，如原子包仍有测试或同包调用方
  依赖旧入口，保留同名、同签名的薄 wrapper，避免现有 `*_wbtest.mbt` 失效。

## 9. 里程碑

以下阶段用于拆分工作；每一阶段都以测试、示例和文档同步更新作为完成标准。

| 阶段 | 交付物 | 完成标准 |
| --- | --- | --- |
| 核心契约 | `SpanContext`、`Context`、`Tracer` / `Span` API、W3C `traceparent` 注入与提取 | 核心包无网络依赖，传播边界测试通过 |
| SDK 基础 | provider、recording span、sampler、Simple/Batch processor、resource、span limits | 采样、limits、processor 行为有单元测试与不变量测试 |
| 导出链路 | protobuf/JSON 编码、响应解析、同步 transport、异步 OTLP transport、重试与超时 | 编码可被标准 Collector 接收，重试与超时路径可测试 |
| 自动埋点 | async HTTP server/client、header 捕获、demo server/client | 示例可编译运行，客户端与服务端可串联同一 trace |
| 工程化收尾 | 环境变量覆盖、facade setup、native/wasm 检查、CI、文档与发布准备 | 默认与 native 目标均通过 check/test，hygiene 检查通过 |

各阶段不要求严格串行：编码器、配置读取和文档可以在核心契约稳定的前提下并行推进；
但涉及公共 API 或传播语义的改动应先补测试，再更新 README 与本文档。

## 10. 风险与取舍

- **上下文无法自动传播到所有任务**：以显式 `Context` 为主，辅以
  `async_runtime` 的 context-aware spawn 和 HTTP 埋点，覆盖最常见的请求链路。
- **MoonBit 与 async 生态仍在演进**：平台相关代码集中在少数包中，核心 API
  保持无 I/O、无运行时依赖。
- **protobuf 生成链可能不稳定**：编码器采用仓库内实现并配套响应解析和契约测试，
  避免把生成器变成用户安装依赖。
- **同步与异步导出能力不同**：gzip 和总超时只在异步 exporter 中保证；同步
  exporter 明确拒绝不支持的压缩，避免发送与 header 不一致的 body。
- **batch 队列必须有界**：溢出时覆盖最旧 span 并记录 dropped 计数，优先保证
  调用方延迟可预测。
- **ambient context 的并发限制**：默认存储只适合同步单流；并发场景显式传
  `Context` 或安装 task-aware storage。

## 11. 验收标准

- `examples/demo_server`、`examples/demo_client` 和 `examples/demo_otlp` 可编译
  并演示完整链路。
- W3C 传播与主流实现互通：合法 header 可提取，非法 header 被安全忽略。
- 导出的 OTLP 请求可被标准 Collector 接收，protobuf 与 JSON 路径都有测试覆盖。
- 无 tracer、无 exporter、空批次、关闭后导出、损坏 ID 等边界情况不会 panic。
- 默认与 native 目标均通过 `moon check` / `moon test`，hygiene 检查通过。
- README 的环境变量、默认值与实际行为一致。

## 12. 术语与缩写

| 术语 | 含义 | 主要入口 |
| --- | --- | --- |
| Trace / Span | 一次分布式调用链及其中的一个操作 | `@sdk.Tracer`、`@sdk.SpanSdk` |
| SpanContext | 跨进程序列化的 trace ID、span ID、flags 与 tracestate | `@api.SpanContext` |
| Context | 进程内不可变的上下文链，携带当前 span 与 baggage | `@context.Context` |
| Baggage | 随请求传播的键值对，可附带 W3C properties | `@context.BaggageEntry`、`@propagation.BaggageEntry` |
| TracerProvider | 持有 resource、sampler、ID generator、limits 与 processors | `@sdk.TracerProviderSdk` |
| Sampler | 为新 span 返回 DROP、RECORD_ONLY 或 RECORD_AND_SAMPLE | `@sdk.Sampler`、`@sdk.SamplingResult` |
| SpanProcessor | 接收 span 生命周期回调，并决定立即或批量导出 | `@sdk.SpanProcessor` |
| SpanExporter | 把一批 `SpanData` 编码并发送到后端 | `@sdk.SpanExporter`、`@otlp.Transport` |
| Propagator | 在 carrier 与 `SpanContext` / baggage 之间注入和提取 | `@propagation.TextMapPropagator` |
| Resource / Scope | 描述服务身份/部署环境，以及 instrumentation scope 元数据 | `@sdk.Resource`、`Tracer::scope_*` |
| OTLP | OpenTelemetry Protocol；本项目实现 OTLP/HTTP 的 protobuf 与 JSON 编码 | `exporter/otlp`、`exporter/otlp_async` |
| BSP | Batch Span Processor，即 `BatchSpanProcessor` | `@sdk.BatchSpanProcessor`、`@sdk.BatchConfig` |
| dropped / failure 计数 | 因队列或 limits 丢弃的 span、请求失败次数等可观测计数 | `dropped_spans()`、`dropped_batches()`、`export_failures()` |
