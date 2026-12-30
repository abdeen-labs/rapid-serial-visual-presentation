package com.abdeen.strobe.engine

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.temporal.ChronoUnit
import kotlin.math.ceil
import kotlin.math.roundToInt

/**
 * Aggregates reading sessions over Week / Month / Year / All periods.
 */
data class ReadingStatistics(
    val period: Period,
    val unit: BucketUnit,
    val buckets: List<Bucket>,
    val plain: ReadingAmount,
    val voiced: ReadingAmount,
    val sessionCount: Int,
    val dayCount: Int,
) {
    enum class Period(val title: String, val phrase: String) {
        WEEK("Week", "in the last 7 days"),
        MONTH("Month", "in the last 30 days"),
        YEAR("Year", "in the last 12 months"),
        ALL("All", "so far"),
    }

    enum class BucketUnit { DAY, MONTH, YEAR }

    data class Bucket(
        val startDate: LocalDate,
        val plain: ReadingAmount = ReadingAmount(),
        val voiced: ReadingAmount = ReadingAmount(),
    ) {
        val total: ReadingAmount get() = plain + voiced
    }

    val total: ReadingAmount get() = plain + voiced
    val isEmpty: Boolean get() = sessionCount == 0

    val dailyAverage: ReadingAmount
        get() {
            val days = dayCount.coerceAtLeast(1).toDouble()
            return ReadingAmount(
                words = (total.words / days).roundToInt(),
                seconds = total.seconds / days,
            )
        }

    val averageSessionSeconds: Double?
        get() = if (sessionCount > 0) total.seconds / sessionCount else null

    val averageBucketSeconds: Double
        get() = total.seconds / buckets.size.coerceAtLeast(1)

    companion object {
        fun compute(
            sessions: List<ReadingSessionSnapshot>,
            period: Period,
            nowEpochMs: Long = System.currentTimeMillis(),
            zoneId: ZoneId = ZoneId.systemDefault(),
        ): ReadingStatistics {
            val today = Instant.ofEpochMilli(nowEpochMs).atZone(zoneId).toLocalDate()
            val earliest = sessions.minOfOrNull {
                Instant.ofEpochMilli(it.startedAtEpochMs).atZone(zoneId).toLocalDate()
            }?.let { minOf(it, today) } ?: today

            val (unit, firstBucket) = when (period) {
                Period.WEEK -> BucketUnit.DAY to today.minusDays(6)
                Period.MONTH -> BucketUnit.DAY to today.minusDays(29)
                Period.YEAR -> BucketUnit.MONTH to today.withDayOfMonth(1).minusMonths(11)
                Period.ALL -> {
                    val days = ChronoUnit.DAYS.between(earliest, today)
                    val months = ChronoUnit.MONTHS.between(earliest.withDayOfMonth(1), today.withDayOfMonth(1))
                    when {
                        days < 30 -> BucketUnit.DAY to earliest
                        months < 24 -> BucketUnit.MONTH to earliest.withDayOfMonth(1)
                        else -> BucketUnit.YEAR to earliest.withDayOfYear(1)
                    }
                }
            }

            val periodStart = if (period == Period.ALL) earliest else firstBucket
            val dayCount = (ChronoUnit.DAYS.between(periodStart, today) + 1).toInt().coerceAtLeast(1)

            val bucketStarts = ArrayList<LocalDate>()
            var cursor = firstBucket
            while (!cursor.isAfter(today)) {
                bucketStarts.add(cursor)
                cursor = when (unit) {
                    BucketUnit.DAY -> cursor.plusDays(1)
                    BucketUnit.MONTH -> cursor.plusMonths(1)
                    BucketUnit.YEAR -> cursor.plusYears(1)
                }
            }
            val bucketMap = bucketStarts.associateWith { Bucket(it) }.toMutableMap()

            var plain = ReadingAmount()
            var voiced = ReadingAmount()
            var count = 0

            for (session in sessions) {
                val date = Instant.ofEpochMilli(session.startedAtEpochMs).atZone(zoneId).toLocalDate()
                if (date.isBefore(periodStart) || date.isAfter(today)) continue
                val key = when (unit) {
                    BucketUnit.DAY -> date
                    BucketUnit.MONTH -> date.withDayOfMonth(1)
                    BucketUnit.YEAR -> date.withDayOfYear(1)
                }
                val b = bucketMap[key]
                if (b != null) {
                    bucketMap[key] = b.copy(
                        plain = b.plain + session.plain,
                        voiced = b.voiced + session.voiced,
                    )
                }
                plain += session.plain
                voiced += session.voiced
                count++
            }

            return ReadingStatistics(
                period = period,
                unit = unit,
                buckets = bucketStarts.map { bucketMap.getValue(it) },
                plain = plain,
                voiced = voiced,
                sessionCount = count,
                dayCount = dayCount,
            )
        }

        fun axisTimes(longestSeconds: Double): List<Double> {
            val m = 60.0
            val h = 3600.0
            val steps = listOf(m, 2 * m, 5 * m, 10 * m, 15 * m, 30 * m, h, 2 * h, 3 * h, 5 * h)
            var step = steps.firstOrNull { longestSeconds <= it * 4 } ?: (10 * h)
            while (longestSeconds > step * 4) step *= 2
            val count = maxOf(1, ceil(longestSeconds / step).toInt())
            return (0..count).map { it * step }
        }
    }
}
