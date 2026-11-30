# WorkManager (the 15-minute run import) creates its Room database by reflection.
# Without this, R8 drops the constructor and the app crashes at launch.
-keep class * extends androidx.room.RoomDatabase { <init>(); }
