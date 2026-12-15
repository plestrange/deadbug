package com.plestrange.deadbug

import android.content.Context
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.HealthConnectFeatures
import androidx.health.connect.client.permission.HealthPermission
import androidx.health.connect.client.records.DistanceRecord
import androidx.health.connect.client.records.ElevationGainedRecord
import androidx.health.connect.client.records.ExerciseSessionRecord
import androidx.health.connect.client.records.HeartRateRecord
import androidx.health.connect.client.records.SpeedRecord
import androidx.health.connect.client.records.TotalCaloriesBurnedRecord
import androidx.health.connect.client.records.metadata.DataOrigin
import androidx.health.connect.client.request.AggregateRequest
import androidx.health.connect.client.request.ReadRecordsRequest
import androidx.health.connect.client.time.TimeRangeFilter
import java.time.Duration
import java.time.Instant
import kotlin.coroutines.cancellation.CancellationException
import org.json.JSONArray
import org.json.JSONObject

/**
 * Reads runs and rides from Health Connect (written there by Garmin Connect) in the
 * shape the API's POST /activities/import takes.
 */
class HealthConnectReader(private val context: Context) {
    companion object {
        /** TEMPORARY: trace runs that ended this recently. */
        private val TRACE_FOR: Duration = Duration.ofHours(3)

        val permissions: Set<String> = setOf(
            HealthPermission.getReadPermission(ExerciseSessionRecord::class),
            HealthPermission.getReadPermission(DistanceRecord::class),
            HealthPermission.getReadPermission(HeartRateRecord::class),
            HealthPermission.getReadPermission(SpeedRecord::class),
            HealthPermission.getReadPermission(ElevationGainedRecord::class),
            HealthPermission.getReadPermission(TotalCaloriesBurnedRecord::class),
        )

        /** Reading while the app isn't open: for the import every 15 minutes. */
        const val backgroundPermission = HealthPermission.PERMISSION_READ_HEALTH_DATA_IN_BACKGROUND

        private val sports = mapOf(
            ExerciseSessionRecord.EXERCISE_TYPE_RUNNING to "running",
            ExerciseSessionRecord.EXERCISE_TYPE_RUNNING_TREADMILL to "running",
            ExerciseSessionRecord.EXERCISE_TYPE_BIKING to "cycling",
            ExerciseSessionRecord.EXERCISE_TYPE_BIKING_STATIONARY to "cycling",
        )
    }

    /** "available", "update_required" or "unavailable". */
    fun status(): String = when (HealthConnectClient.getSdkStatus(context)) {
        HealthConnectClient.SDK_AVAILABLE -> "available"
        HealthConnectClient.SDK_UNAVAILABLE_PROVIDER_UPDATE_REQUIRED -> "update_required"
        else -> "unavailable"
    }

    private val client by lazy { HealthConnectClient.getOrCreate(context) }

    suspend fun hasPermissions(): Boolean =
        client.permissionController.getGrantedPermissions().containsAll(permissions)

    /** Whether this phone's Health Connect lets apps read in the background at all. */
    fun backgroundAvailable(): Boolean =
        status() == "available" &&
            client.features.getFeatureStatus(
                HealthConnectFeatures.FEATURE_READ_HEALTH_DATA_IN_BACKGROUND
            ) == HealthConnectFeatures.FEATURE_STATUS_AVAILABLE

    /** "on", "off" (could be allowed) or "unavailable". */
    suspend fun backgroundStatus(): String = when {
        !backgroundAvailable() -> "unavailable"
        backgroundPermission in client.permissionController.getGrantedPermissions() -> "on"
        else -> "off"
    }

    /** Everything to ask for: the background read too, where there is one. */
    fun permissionsToRequest(): Set<String> =
        if (backgroundAvailable()) permissions + backgroundPermission else permissions

    /** Runs and rides that ended after [since], as a JSON array. */
    suspend fun read(since: Instant): String {
        val sessions = mutableListOf<ExerciseSessionRecord>()
        var page: String? = null
        do {
            val response = client.readRecords(
                ReadRecordsRequest(
                    ExerciseSessionRecord::class,
                    TimeRangeFilter.after(since),
                    pageToken = page,
                )
            )
            sessions += response.records
            page = response.pageToken
        } while (page != null)

        val out = JSONArray()
        for (s in sessions) {
            val sport = sports[s.exerciseType] ?: continue
            out.put(describe(s, sport))
        }
        return out.toString()
    }

    private suspend fun describe(s: ExerciseSessionRecord, sport: String): JSONObject {
        val range = TimeRangeFilter.between(s.startTime, s.endTime)
        val origin = setOf(DataOrigin(s.metadata.dataOrigin.packageName))
        val totals = client.aggregate(
            AggregateRequest(
                setOf(
                    DistanceRecord.DISTANCE_TOTAL,
                    ElevationGainedRecord.ELEVATION_GAINED_TOTAL,
                    TotalCaloriesBurnedRecord.ENERGY_TOTAL,
                    HeartRateRecord.BPM_AVG,
                    HeartRateRecord.BPM_MAX,
                    ExerciseSessionRecord.EXERCISE_DURATION_TOTAL,
                ),
                range,
                origin,
            )
        )
        val heartRate = JSONArray()
        val hearts = readAll(HeartRateRecord::class, range, origin)
        for (record in hearts) {
            for (sample in record.samples) {
                val t = Duration.between(s.startTime, sample.time).seconds
                if (t >= 0) heartRate.put(JSONArray().put(t).put(sample.beatsPerMinute))
            }
        }

        var distance = totals[DistanceRecord.DISTANCE_TOTAL]?.inMeters
        var estimated = false
        if (distance == null) {
            // Garmin sometimes leaves distance out but writes speed every few seconds.
            distance = distanceFromSpeed(readAll(SpeedRecord::class, range, origin), s.endTime)
            estimated = distance != null
        }
        val duration = totals[ExerciseSessionRecord.EXERCISE_DURATION_TOTAL]
            ?: Duration.between(s.startTime, s.endTime)

        val out = JSONObject()
        // TEMPORARY (Dec 2026): how Garmin fills in a run that just ended, to
        // learn when its numbers are complete. The app logs this and strips it
        // before upload. Remove once that's decided.
        if (s.endTime.isAfter(Instant.now().minus(TRACE_FOR))) {
            val state = try {
                trace(s, range, origin, distance, estimated, hearts)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                "failed: $e"
            }
            out.put(
                "_trace",
                JSONObject()
                    .put("id", s.metadata.id.take(8))
                    .put("read", fromEnd(s, Instant.now()))
                    .put("state", state),
            )
        }
        return out
            .put("sport", sport)
            .put("source_record_id", s.metadata.id)
            .put("source_app", s.metadata.dataOrigin.packageName)
            .put("external_id", s.metadata.clientRecordId ?: JSONObject.NULL)
            .put("started_at", s.startTime.toString())
            .put("ended_at", s.endTime.toString())
            .put("utc_offset_s", s.startZoneOffset?.totalSeconds ?: JSONObject.NULL)
            // To the nearest second, as Garmin Connect shows it: 629.7 s is 10:30.
            .put("duration_s", (duration.toMillis() + 500) / 1000)
            .put("distance_m", distance ?: JSONObject.NULL)
            .put("distance_estimated", estimated)
            .put(
                "elevation_gain_m",
                totals[ElevationGainedRecord.ELEVATION_GAINED_TOTAL]?.inMeters ?: JSONObject.NULL,
            )
            .put(
                "calories_kcal",
                totals[TotalCaloriesBurnedRecord.ENERGY_TOTAL]?.inKilocalories?.toInt()
                    ?: JSONObject.NULL,
            )
            .put("heart_rate_avg", totals[HeartRateRecord.BPM_AVG] ?: JSONObject.NULL)
            .put("heart_rate_max", totals[HeartRateRecord.BPM_MAX] ?: JSONObject.NULL)
            .put("heart_rate", if (heartRate.length() == 0) JSONObject.NULL else heartRate)
    }

    /** TEMPORARY: [t] as seconds from the end of [s], e.g. "end+640s". */
    private fun fromEnd(s: ExerciseSessionRecord, t: Instant?): String {
        if (t == null) return "-"
        val seconds = Duration.between(s.endTime, t).seconds
        return if (seconds >= 0) "end+${seconds}s" else "end${seconds}s"
    }

    /**
     * TEMPORARY: what Health Connect holds for [s] right now, in one line. All
     * times are from the end of the run, so the line only changes when the
     * data does, and the app logs only changes.
     */
    private suspend fun trace(
        s: ExerciseSessionRecord,
        range: TimeRangeFilter,
        origin: Set<DataOrigin>,
        distance: Double?,
        estimated: Boolean,
        hearts: List<HeartRateRecord>,
    ): String {
        fun after(t: Instant?) = fromEnd(s, t)
        val distances = readAll(DistanceRecord::class, range, origin)
        val speeds = readAll(SpeedRecord::class, range, origin)
        val speedSamples = speeds.flatMap { it.samples }
        val heartSamples = hearts.flatMap { it.samples }
        return buildString {
            append("session modified ${after(s.metadata.lastModifiedTime)}")
            append(" v${s.metadata.clientRecordVersion}")
            append(" | sent ${distance?.let { "%.1f m".format(it) } ?: "no distance"}")
            if (estimated) append(" (from speed)")
            append(" | distance: ${distances.size} records")
            if (distances.isNotEmpty()) {
                append(", %.1f m".format(distances.sumOf { it.distance.inMeters }))
                append(", ${after(distances.minOf { it.startTime })}")
                append(" to ${after(distances.maxOf { it.endTime })}")
                append(", modified ${after(distances.maxOf { it.metadata.lastModifiedTime })}")
            }
            append(" | speed: ${speeds.size} records, ${speedSamples.size} samples")
            if (speedSamples.isNotEmpty()) {
                append(", last ${after(speedSamples.maxOf { it.time })}")
                append(", modified ${after(speeds.maxOf { it.metadata.lastModifiedTime })}")
            }
            append(" | heart rate: ${heartSamples.size} samples")
            if (heartSamples.isNotEmpty()) {
                append(", last ${after(heartSamples.maxOf { it.time })}")
                append(", modified ${after(hearts.maxOf { it.metadata.lastModifiedTime })}")
            }
        }
    }

    private suspend fun <T : androidx.health.connect.client.records.Record> readAll(
        type: kotlin.reflect.KClass<T>,
        range: TimeRangeFilter,
        origin: Set<DataOrigin>,
    ): List<T> {
        val records = mutableListOf<T>()
        var page: String? = null
        do {
            val response = client.readRecords(
                ReadRecordsRequest(type, range, origin, pageToken = page)
            )
            records += response.records
            page = response.pageToken
        } while (page != null)
        return records
    }

    /** Speed × time between readings, the last one held until [end]. */
    private fun distanceFromSpeed(records: List<SpeedRecord>, end: Instant): Double? {
        val samples = records.flatMap { it.samples }.sortedBy { it.time }
        if (samples.size < 2) return null
        var meters = 0.0
        for ((i, sample) in samples.withIndex()) {
            val next = samples.getOrNull(i + 1)?.time ?: end
            val seconds = Duration.between(sample.time, next).toMillis() / 1000.0
            if (seconds > 0) meters += sample.speed.inMetersPerSecond * seconds
        }
        return meters
    }
}
