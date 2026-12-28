#include "nool_backend.h"

#include "logos_protocol.h"
#include "logos_qt_lp_bridge.h"
#include "logos_sdk.h"
#include "nool_host.h"

#include <QCborValue>
#include <QCoreApplication>
#include <QDebug>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QMetaObject>
#include <QPointer>
#include <QTimer>
#include <QStandardPaths>
#include <QThread>
#include <QUrl>

#include <algorithm>
#include <cstring>
#include <chrono>
#include <cmath>
#include <future>
#include <memory>
#include <utility>

namespace {

// -- QVariant -> Logos deterministic CBOR --------------------------------------------------------
//
// The contract's shapes only: maps (text keys, sorted by their encoded bytes, null members left
// out: an absent optional), arrays, text, bytes, bools and integers. QML numbers arrive as
// doubles; an integral one is an integer, as the contract has no floats.

void head(QByteArray& out, quint8 major, quint64 n)
{
    const quint8 m = static_cast<quint8>(major << 5);
    if (n < 24) {
        out.append(char(m | n));
    } else if (n <= 0xff) {
        out.append(char(m | 24));
        out.append(char(n));
    } else if (n <= 0xffff) {
        out.append(char(m | 25));
        for (int s = 8; s >= 0; s -= 8) out.append(char((n >> s) & 0xff));
    } else if (n <= 0xffffffffull) {
        out.append(char(m | 26));
        for (int s = 24; s >= 0; s -= 8) out.append(char((n >> s) & 0xff));
    } else {
        out.append(char(m | 27));
        for (int s = 56; s >= 0; s -= 8) out.append(char((n >> s) & 0xff));
    }
}

void encodeInt(QByteArray& out, qint64 v)
{
    if (v >= 0) head(out, 0, quint64(v));
    else head(out, 1, quint64(-(v + 1)));
}

void encodeText(QByteArray& out, const QString& s)
{
    const QByteArray u = s.toUtf8();
    head(out, 3, quint64(u.size()));
    out.append(u);
}

bool isNull(const QVariant& v)
{
    return !v.isValid() || v.isNull();
}

void encode(QByteArray& out, const QVariant& in)
{
    const QVariant& v = in;
    switch (v.metaType().id()) {
    case QMetaType::Bool:
        out.append(char(v.toBool() ? 0xf5 : 0xf4));
        return;
    case QMetaType::Int:
    case QMetaType::Long:
    case QMetaType::LongLong:
    case QMetaType::Short:
    case QMetaType::Char:
    case QMetaType::SChar:
        encodeInt(out, v.toLongLong());
        return;
    case QMetaType::UInt:
    case QMetaType::ULong:
    case QMetaType::ULongLong:
    case QMetaType::UShort:
    case QMetaType::UChar:
        head(out, 0, v.toULongLong());
        return;
    case QMetaType::Double:
    case QMetaType::Float: {
        const double d = v.toDouble();
        if (std::isfinite(d) && std::floor(d) == d && std::fabs(d) < 9.0e18) {
            encodeInt(out, qint64(d));
        } else {
            // Not in the contract; sent as a float64 so the backend names the mismatch.
            out.append(char(0xfb));
            quint64 bits;
            std::memcpy(&bits, &d, sizeof bits);
            for (int s = 56; s >= 0; s -= 8) out.append(char((bits >> s) & 0xff));
        }
        return;
    }
    case QMetaType::QByteArray: {
        const QByteArray b = v.toByteArray();
        head(out, 2, quint64(b.size()));
        out.append(b);
        return;
    }
    case QMetaType::QString:
        encodeText(out, v.toString());
        return;
    case QMetaType::QUrl:
        encodeText(out, v.toUrl().toString());
        return;
    case QMetaType::QStringList:
    case QMetaType::QVariantList: {
        const QVariantList list = v.toList();
        head(out, 4, quint64(list.size()));
        for (const auto& e : list) encode(out, e);
        return;
    }
    case QMetaType::QVariantMap:
    case QMetaType::QVariantHash: {
        const QVariantMap map = v.toMap();
        std::vector<std::pair<QByteArray, QByteArray>> entries;
        for (auto it = map.cbegin(); it != map.cend(); ++it) {
            if (isNull(it.value())) continue;
            QByteArray k, val;
            encodeText(k, it.key());
            encode(val, it.value());
            entries.emplace_back(std::move(k), std::move(val));
        }
        std::sort(entries.begin(), entries.end(), [](const auto& a, const auto& b) { return a.first < b.first; });
        head(out, 5, quint64(entries.size()));
        for (const auto& [k, val] : entries) {
            out.append(k);
            out.append(val);
        }
        return;
    }
    default:
        if (v.canConvert<QVariantMap>()) return encode(out, v.toMap());
        if (v.canConvert<QVariantList>()) return encode(out, v.toList());
        encodeText(out, v.toString());
    }
}

QVariant decode(const QByteArray& cbor)
{
    return QCborValue::fromCbor(cbor).toVariant();
}

// -- nool-host's callbacks ------------------------------------------------------------------------

void onViewEvent(void* ud, int side, const char* id, const uint8_t* cbor, size_t len)
{
    static_cast<NoolBackend*>(ud)->postEvent(
        side, QString::fromUtf8(id), QByteArray(reinterpret_cast<const char*>(cbor), qsizetype(len)));
}

int onDelivery(void* ud, const char* op, const char* topic, const uint8_t* payload, size_t len,
               char* err, size_t cap)
{
    QString e;
    const int rc = static_cast<NoolBackend*>(ud)->delivery(
        QString::fromUtf8(op), QString::fromUtf8(topic),
        QByteArray(reinterpret_cast<const char*>(payload), qsizetype(len)), e);
    if (rc != 0 && err && cap) {
        const QByteArray m = e.toUtf8().left(qsizetype(cap) - 1);
        std::memcpy(err, m.constData(), size_t(m.size()));
        err[m.size()] = 0;
    }
    return rc;
}

void onLog(void* ud, const char* line)
{
    static_cast<NoolBackend*>(ud)->log(QString::fromUtf8(line));
}

// A file beside this plugin.
QString besidePlugin(const std::string& modulePath, const char* name)
{
    QFileInfo fi(QString::fromStdString(modulePath));
    const QDir dir = fi.isDir() ? QDir(fi.absoluteFilePath()) : fi.absoluteDir();
    return dir.absoluteFilePath(QString::fromLatin1(name));
}

// The name this plugin calls other modules by.
std::string callsAs;

}  // namespace

// This plugin's functions for calling other modules, for the hub, which has none of its own and
// asks here (nool-module, rust-lib/chain/src/protocol.rs: the same functions in the same
// order).
struct NoolProtocol {
    decltype(&lp_protocol_version) version = &lp_protocol_version;
    decltype(&lp_protocol_abi_major) abiMajor = &lp_protocol_abi_major;
    decltype(&lp_string_free) stringFree = &lp_string_free;
    decltype(&lp_grant_host_services) grantHostServices = &lp_grant_host_services;
    decltype(&lp_client_create) clientCreate = &lp_client_create;
    decltype(&lp_client_destroy) clientDestroy = &lp_client_destroy;
    decltype(&lp_invoke) invoke = &lp_invoke;
    decltype(&lp_invoke_async) invokeAsync = &lp_invoke_async;
    decltype(&lp_token_save) tokenSave = &lp_token_save;
    decltype(&lp_subscribe) subscribe = &lp_subscribe;
    decltype(&lp_unsubscribe) unsubscribe = &lp_unsubscribe;
    decltype(&lp_client_set_subscription_status_cb) setStatusCb = &lp_client_set_subscription_status_cb;
    decltype(&lp_client_set_subscription_options) setOptions = &lp_client_set_subscription_options;
    decltype(&lp_client_subscription_generation) generation = &lp_client_subscription_generation;
    decltype(&lp_client_rearm_subscriptions) rearm = &lp_client_rearm_subscriptions;
};

extern "C" Q_DECL_EXPORT const NoolProtocol* nool_protocol(const char** origin)
{
    static const NoolProtocol table;
    *origin = callsAs.c_str();
    return &table;
}

// -- the pages model ------------------------------------------------------------------------------

namespace nool {

PagesModel::PagesModel(QStringList roles, QObject* parent)
    : QAbstractListModel(parent), roles_(std::move(roles))
{
}

int PagesModel::rowCount(const QModelIndex& parent) const
{
    return parent.isValid() ? 0 : int(rows_.size());
}

QVariant PagesModel::data(const QModelIndex& index, int role) const
{
    if (!index.isValid() || index.row() < 0 || index.row() >= rows_.size()) return {};
    const int r = role - Qt::UserRole - 1;
    if (r < 0 || r >= roles_.size()) return {};
    return rows_.at(index.row()).toMap().value(roles_.at(r));
}

QHash<int, QByteArray> PagesModel::roleNames() const
{
    QHash<int, QByteArray> names;
    for (int i = 0; i < roles_.size(); ++i) names.insert(Qt::UserRole + 1 + i, roles_.at(i).toUtf8());
    return names;
}

// As removes and inserts, not a model reset: Basecamp 0.4.x's QtRO model replica misses
// a reset's new rows.
void PagesModel::reset(const QVariantList& rows)
{
    if (!rows_.isEmpty()) {
        beginRemoveRows({}, 0, int(rows_.size()) - 1);
        rows_.clear();
        endRemoveRows();
    }
    if (!rows.isEmpty()) {
        beginInsertRows({}, 0, int(rows.size()) - 1);
        rows_ = rows;
        endInsertRows();
        pushData(0, int(rows.size()));
    }
}

// A QtRO replica learns an inserted row's values only from a later dataChanged.
void PagesModel::pushData(int first, int count)
{
    if (count > 0) Q_EMIT dataChanged(index(first), index(first + count - 1));
}

void PagesModel::apply(const QVariantList& ops)
{
    for (const auto& o : ops) {
        const QVariantMap op = o.toMap();
        const QString kind = op.value(QStringLiteral("op")).toString();
        const int index = op.value(QStringLiteral("index")).toInt();
        const QVariantList rows = op.value(QStringLiteral("rows")).toList();
        if (kind == QLatin1String("reset")) {
            reset(rows);
        } else if (kind == QLatin1String("insert")) {
            if (rows.isEmpty() || index < 0 || index > rows_.size()) continue;
            beginInsertRows({}, index, index + int(rows.size()) - 1);
            for (int i = 0; i < rows.size(); ++i) rows_.insert(index + i, rows.at(i));
            endInsertRows();
            pushData(index, int(rows.size()));
        } else if (kind == QLatin1String("update")) {
            if (rows.isEmpty() || index < 0 || index + rows.size() > rows_.size()) continue;
            for (int i = 0; i < rows.size(); ++i) rows_[index + i] = rows.at(i);
            Q_EMIT dataChanged(this->index(index), this->index(index + int(rows.size()) - 1));
        } else if (kind == QLatin1String("remove")) {
            const int count = op.value(QStringLiteral("count")).toInt();
            if (count <= 0 || index < 0 || index + count > rows_.size()) continue;
            beginRemoveRows({}, index, index + count - 1);
            rows_.remove(index, count);
            endRemoveRows();
        }
    }
}

}  // namespace nool

// -- the backend ----------------------------------------------------------------------------------

NoolBackend::NoolBackend(QObject* parent)
    : NoolSimpleSource(parent), pages_(new nool::PagesModel(pageRoles(), this)),
      besidePages_(new nool::PagesModel(pageRoles(), this))
{
}

NoolBackend::~NoolBackend()
{
    stopping_ = true;
    work_.waitForDone();
    if (NoolHost* h = host_.exchange(nullptr)) nool_host_stop(h);
}

QAbstractItemModel* NoolBackend::pages() const
{
    return pages_;
}

void NoolBackend::log(const QString& line) const
{
    qInfo().noquote() << "nool:" << line;
}

// The suffix the flake gives nool_lcn_{hub,ui} on this platform (bc04/flake.nix, postInstall).
#if defined(_WIN32)
#define NOOL_LIB_SUFFIX ".dll"
#elif defined(__APPLE__)
#define NOOL_LIB_SUFFIX ".dylib"
#else
#define NOOL_LIB_SUFFIX ".so"
#endif

void NoolBackend::onContextReady()
{
    const QString hub = besidePlugin(modulePath(), "nool_lcn_hub" NOOL_LIB_SUFFIX);
    const QString ui = besidePlugin(modulePath(), "nool_lcn_ui" NOOL_LIB_SUFFIX);
    QString state = QString::fromStdString(instancePersistencePath());
    if (state.isEmpty())
        state = QStandardPaths::writableLocation(QStandardPaths::AppDataLocation) + QStringLiteral("/nool");
    QDir().mkpath(state);

    armDeliveryEvents();

    NoolHostHooks hooks{};
    hooks.user_data = this;
    hooks.view_event = &onViewEvent;
    hooks.delivery = &onDelivery;
    hooks.log = &onLog;
    char err[512] = {0};
    NoolHost* h = nool_host_start(hub.toUtf8().constData(), ui.toUtf8().constData(),
                                  state.toUtf8().constData(), hooks, err, sizeof err);
    if (!h) {
        log(QStringLiteral("could not start: %1").arg(QString::fromUtf8(err)));
        setStatusMessage(QStringLiteral("Nool could not start: %1").arg(QString::fromUtf8(err)));
        return;
    }
    host_ = h;
    // Reading and keeping editor lists on the chain, through the node in blockchain_module. The
    // host's token, for the calls the hub makes, comes with a client of our own.
    LogosAPI* api = modules().api;
    logos::qt::LpBridge::forTarget(api, QStringLiteral("blockchain_module"))->client();
    callsAs = api->moduleName().toStdString();
    call(0, "connect_chain", {{QStringLiteral("plugin"), besidePlugin(modulePath(), "nool_backend_plugin" NOOL_LIB_SUFFIX)}});
    hydrate();
    openPictures(state);
    setHostReady(true);
}

LogosShutdown NoolBackend::aboutToUnload()
{
    stopping_ = true;
    setHostReady(false);
    work_.waitForDone();
    // The hub flushes its spaces as it stops; nothing it waits on needs this thread (delivery
    // calls see `stopping_` and give up).
    if (NoolHost* h = host_.exchange(nullptr)) nool_host_stop(h);
    return LogosShutdown::Synchronous;
}

// The view state and the page list as they stand; events keep them current from here.
void NoolBackend::hydrate()
{
    const QVariantMap now = viewState(0);
    const QVariantMap vs = now.value(QStringLiteral("state")).toMap();
    for (auto it = vs.cbegin(); it != vs.cend(); ++it) setStateField(it.key(), it.value());
    setPageRows(pages_->rows());
}

// How a side stands: { state, rows }.
QVariantMap NoolBackend::viewState(int side)
{
    const QVariant state = call(side, "get_view_state", {});
    const QVariantMap snap = call(side, "pages_snapshot", {}).toMap();
    const QVariantList rows = snap.value(QStringLiteral("rows")).toList();
    log(QStringLiteral("hydrate: %1 page(s), revision %2")
            .arg(rows.size()).arg(snap.value(QStringLiteral("revision")).toString()));
    (side ? besidePages_ : pages_)->reset(rows);
    return {{QStringLiteral("state"), state}, {QStringLiteral("rows"), rows}};
}

QVariant NoolBackend::ask_beside(QVariantMap ask)
{
    const QByteArray method = ask.value(QStringLiteral("method")).toString().toLatin1();
    const QVariantMap args = ask.value(QStringLiteral("args")).toMap();
    if (method == "open") {
        beside_ = true;
        return viewState(1);
    }
    if (method == "upload_image") return uploadImage(1, args);
    if (method == "request_original") return original(1, args);
    return forward(1, method.constData(), args);
}

void NoolBackend::sayBeside(const QString& name, const QVariantMap& payload)
{
    if (beside_) Q_EMIT besideSaid({{QStringLiteral("name"), name}, {QStringLiteral("payload"), payload}});
}

QVariant NoolBackend::call(int side, const char* method, const QVariantMap& args, QString* errOut)
{
    NoolHost* h = host_.load();
    if (!h) {
        if (errOut) *errOut = QStringLiteral("Nool is not running");
        return {};
    }
    QByteArray req;
    encode(req, args);
    uint8_t* out = nullptr;
    size_t outLen = 0;
    char err[512] = {0};
    const int rc = nool_host_call(h, side, method, reinterpret_cast<const uint8_t*>(req.constData()),
                                  size_t(req.size()), &out, &outLen, err, sizeof err);
    if (rc != 0) {
        const QString msg = QString::fromUtf8(err);
        log(QStringLiteral("%1: %2").arg(QLatin1String(method), msg));
        if (errOut) *errOut = msg;
        return {};
    }
    const QByteArray resp(reinterpret_cast<const char*>(out), qsizetype(outLen));
    nool_host_free(out, outLen);
    return decode(resp);
}

// A view call: the response map, a failure arm as it came, or { failure } for a call that
// never reached the backend (so the view's error path sees one shape).
QVariant NoolBackend::forward(int side, const char* method, const QVariantMap& args)
{
    QString err;
    QVariant r = call(side, method, args, &err);
    if (!r.isValid()) {
        return QVariantMap{{QStringLiteral("failure"),
                            QVariantMap{{QStringLiteral("code"), QStringLiteral("unavailable")},
                                        {QStringLiteral("detail"), err}}}};
    }
    return r;
}

void NoolBackend::postEvent(int side, QString id, QByteArray cbor)
{
    if (stopping_) return;
    QPointer<NoolBackend> self(this);
    QMetaObject::invokeMethod(this, [self, side, id = std::move(id), cbor = std::move(cbor)] {
        if (self) self->handleEvent(side, id, cbor);
    }, Qt::QueuedConnection);
}

void NoolBackend::handleEvent(int side, const QString& id, const QByteArray& cbor)
{
    const QVariantMap ev = decode(cbor).toMap();
    if (side > 0) {
        // Named as in the contract, without what is around that.
        const QString name = id.section(QLatin1Char('.'), -1).chopped(int(sizeof "_event") - 1);
        if (name == QLatin1String("agents_picture")) return;  // the first side sees to it
        if (name != QLatin1String("pages_delta")) return sayBeside(name, ev);
        besidePages_->apply(ev.value(QStringLiteral("ops")).toList());
        sayBeside(QStringLiteral("pages"), {{QStringLiteral("rows"), besidePages_->rows()}});
    } else if (id == QLatin1String("nool_view.view_state_changed_event")) {
        for (auto it = ev.cbegin(); it != ev.cend(); ++it) setStateField(it.key(), it.value());
    } else if (id == QLatin1String("nool_view.pages_delta_event")) {
        const QVariantList ops = ev.value(QStringLiteral("ops")).toList();
        QStringList kinds;
        for (const QVariant& op : ops) kinds << op.toMap().value(QStringLiteral("op")).toString();
        pages_->apply(ops);
        setPageRows(pages_->rows());
        log(QStringLiteral("pages_delta: %1 -> %2 row(s)").arg(kinds.join(QLatin1Char(','))).arg(pages_->rowCount()));
    } else if (id == QLatin1String("nool_view.agents_picture_event")) {
        agentPicture(ev);
    } else if (!emitEvent(id, ev)) {
        log(QStringLiteral("event %1 has no signal").arg(id));
    }
}

// -- delivery_module ------------------------------------------------------------------------------

// From nool-host's threads: run on the main thread, where the module's client lives, and wait
// (bounded: a stuck call must not hold the hub's network thread forever).
int NoolBackend::delivery(const QString& op, const QString& topic, const QByteArray& payload, QString& err)
{
    if (stopping_) {
        err = QStringLiteral("stopping");
        return 1;
    }
    auto done = std::make_shared<std::promise<std::pair<int, QString>>>();
    auto once = std::make_shared<std::atomic<bool>>(false);
    auto finish = [done, once](int rc, QString e) {
        if (!once->exchange(true)) done->set_value({rc, std::move(e)});
    };
    auto result = done->get_future();
    QPointer<NoolBackend> self(this);
    QMetaObject::invokeMethod(this, [self, finish, op, topic, payload] {
        if (!self) return finish(1, QStringLiteral("gone"));
        self->deliveryOnMain(op, topic, payload, finish);
    }, Qt::QueuedConnection);
    const auto timeout = op == QLatin1String("start") ? std::chrono::seconds(120) : std::chrono::seconds(15);
    const auto deadline = std::chrono::steady_clock::now() + timeout;
    while (result.wait_for(std::chrono::milliseconds(100)) != std::future_status::ready) {
        if (stopping_) {
            err = QStringLiteral("stopping");
            return 1;
        }
        if (std::chrono::steady_clock::now() > deadline) {
            err = QStringLiteral("delivery_module did not answer %1").arg(op);
            return 1;
        }
    }
    auto [rc, e] = result.get();
    err = e;
    return rc;
}

// Basecamp 0.4.x's delivery_module, through the typed wrappers the builder generates for
// metadata.json#dependencies. Asynchronous: a start can take tens of seconds, and this thread
// serves the view.
namespace {

QString resultError(const LogosResult& r)
{
    const QString e = r.getError();
    return e.isEmpty() ? QStringLiteral("failed") : e;
}

bool isQueueFull(const QString& e)
{
    const QString l = e.toLower();
    return l.contains(QLatin1String("queuefull")) || l.contains(QLatin1String("queue full"));
}

bool saysAlready(const QString& e)
{
    const QString l = e.toLower();
    return l.contains(QLatin1String("already")) || l.contains(QLatin1String("exist"))
        || l.contains(QLatin1String("running"));
}

}  // namespace

void NoolBackend::deliveryOnMain(const QString& op, const QString& topic, const QByteArray& payload,
                                      std::function<void(int, QString)> done)
{
    auto& d = modules().delivery_module;
    auto answer = [done](const LogosResult& r) {
        if (r.success) done(0, {});
        else done(1, resultError(r));
    };
    if (op == QLatin1String("subscribe")) {
        d.subscribeAsync(topic, answer);
    } else if (op == QLatin1String("unsubscribe")) {
        d.unsubscribeAsync(topic, answer);
    } else if (op == QLatin1String("send")) {
        sendPaced(topic, payload, std::move(done), 50, 0);
    } else if (op == QLatin1String("start")) {
        // The node is one per Basecamp: another app may have made and started it already.
        const LogosResult running = d.getNodeInfo(QStringLiteral("IsRunning"));
        if (running.success && running.getString() == QLatin1String("true")) {
            log(QStringLiteral("delivery node already running"));
            done(0, {});
            return;
        }
        // Ephemeral ports (no bare kernel fields), so two Basecamps on one machine coexist.
        // The preset would send through mix first, and plainly only when that has failed twice, some
        // 10 s later. What travels is encrypted; this gives up hiding who sent it.
        const QString cfg = QStringLiteral(
            R"({"mode":"Core","preset":"logos.dev","messagingOverrides":{"anonymityLevel":"None"}})");
        log(QStringLiteral("delivery createNode %1").arg(cfg));
        QPointer<NoolBackend> self(this);
        d.createNodeAsync(cfg, [self, done](LogosResult created) {
            if (!self) return done(1, QStringLiteral("gone"));
            if (!created.success && !saysAlready(created.getError())) {
                return done(1, QStringLiteral("createNode: %1").arg(resultError(created)));
            }
            QMetaObject::invokeMethod(self, [self, done] {
                if (!self) return done(1, QStringLiteral("gone"));
                // start() only dispatches; nodeStarted says when the node can carry messages.
                self->pendingStarts_.push_back(done);
                self->modules().delivery_module.startAsync([self](LogosResult started) {
                    if (started.success || saysAlready(started.getError())) return;
                    const QString e = QStringLiteral("start: %1").arg(resultError(started));
                    QMetaObject::invokeMethod(self, [self, e] {
                        if (self) self->finishStarts(false, e);
                    }, Qt::QueuedConnection);
                });
            }, Qt::QueuedConnection);
        });
    } else {
        done(1, QStringLiteral("unknown delivery op %1").arg(op));
    }
}

// delivery_module's send queue is bounded: a burst (an image's blocks, a long paste) fills it
// and it answers "send queue full". That is backpressure, not a lost message: wait and send the
// same message again, so the hub's sender slows to the network's pace instead of dropping
// messages for the next sync exchange to repair. Bounded inside delivery()'s 15 s wait.
void NoolBackend::sendPaced(const QString& topic, const QByteArray& payload,
                                 std::function<void(int, QString)> done, int delayMs, int waitedMs)
{
    QPointer<NoolBackend> self(this);
    modules().delivery_module.sendAsync(topic, payload, [self, topic, payload, done, delayMs, waitedMs](
                                                            const LogosResult& r) {
        if (r.success) return done(0, {});
        const QString e = resultError(r);
        if (!self || self->stopping_ || !isQueueFull(e) || waitedMs + delayMs > 12000) return done(1, e);
        QMetaObject::invokeMethod(self, [self, topic, payload, done, delayMs, waitedMs] {
            if (!self) return done(1, QStringLiteral("gone"));
            if (waitedMs == 0) self->log(QStringLiteral("delivery send queue full; pacing"));
            QTimer::singleShot(delayMs, self, [self, topic, payload, done, delayMs, waitedMs] {
                if (!self) return done(1, QStringLiteral("gone"));
                self->sendPaced(topic, payload, done, std::min(delayMs * 2, 800), waitedMs + delayMs);
            });
        }, Qt::QueuedConnection);
    });
}

// Answers every start waiting on the node.
void NoolBackend::finishStarts(bool ok, const QString& message)
{
    log(ok ? QStringLiteral("delivery node started") : QStringLiteral("delivery node failed: %1").arg(message));
    auto waiting = std::move(pendingStarts_);
    pendingStarts_.clear();
    for (auto& done : waiting) done(ok ? 0 : 1, ok ? QString() : message);
}

void NoolBackend::armDeliveryEvents()
{
    if (deliveryEventsArmed_) return;
    deliveryEventsArmed_ = true;
    auto& d = modules().delivery_module;
    // These arrive on delivery_module's dispatch thread; nool-host only queues them.
    d.onMessageReceived([this](const QString& hash, const QString& topic, QByteArray payload,
                               const QString& /*source*/, qlonglong timestamp) {
        NoolHost* h = host_.load();
        if (!h || stopping_) return;
        nool_host_delivery_message(h, hash.toUtf8().constData(), topic.toUtf8().constData(),
                                   reinterpret_cast<const uint8_t*>(payload.constData()),
                                   size_t(payload.size()), timestamp);
    });
    d.onNodeStarted([this](bool success, const QString& message, qlonglong) {
        QMetaObject::invokeMethod(this, [this, success, message] {
            finishStarts(success, message);
        }, Qt::QueuedConnection);
    });
    d.onConnectionStateChanged([this](const QString& status, qlonglong) {
        NoolHost* h = host_.load();
        if (!h || stopping_) return;
        log(QStringLiteral("delivery connection: %1").arg(status));
        nool_host_delivery_connection(h, status.toUtf8().constData());
    });
}

// The contract-generated slot forwarders, setStateField, emitEvent and pageRoles.
#include "nool_glue.cpp.inc"
