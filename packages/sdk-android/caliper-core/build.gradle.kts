import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    kotlin("jvm")
    `maven-publish`
    signing
}

group = "io.github.caliper-apm"
version = providers.gradleProperty("caliperVersion").orElse("1.12.1").get()

java {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
    withSourcesJar()
    withJavadocJar()
}

kotlin {
    compilerOptions {
        jvmTarget.set(JvmTarget.JVM_17)
    }
}

dependencies {
    testImplementation("junit:junit:4.13.2")
}

publishing {
    publications {
        create<MavenPublication>("maven") {
            from(components["java"])
            artifactId = "caliper-core"
            pom {
                name.set("Caliper APM Core")
                description.set("Pure-Kotlin Zero-Lie telemetry core, FNV-1a policy lease engine, session/span contract, and offline spool for Caliper APM.")
                url.set("https://github.com/caliper-apm/caliper")
                licenses {
                    license {
                        name.set("The Apache License, Version 2.0")
                        url.set("https://www.apache.org/licenses/LICENSE-2.0.txt")
                    }
                }
                developers {
                    developer {
                        id.set("caliper-apm")
                        name.set("Caliper APM Maintainers")
                        url.set("https://github.com/caliper-apm/caliper")
                    }
                }
                scm {
                    connection.set("scm:git:git://github.com/caliper-apm/caliper.git")
                    developerConnection.set("scm:git:ssh://github.com/caliper-apm/caliper.git")
                    url.set("https://github.com/caliper-apm/caliper")
                }
            }
        }
    }
    repositories {
        val stagingDir = providers.gradleProperty("caliperMavenStagingDir").orNull
        if (!stagingDir.isNullOrBlank()) {
            maven {
                name = "StagingDir"
                url = uri(file(stagingDir))
            }
        }
    }
}

signing {
    val signingKey = providers.environmentVariable("CALIPER_SIGNING_KEY").orNull
    val signingPassword = providers.environmentVariable("CALIPER_SIGNING_PASSWORD").orNull
    isRequired = !signingKey.isNullOrBlank()
    if (!signingKey.isNullOrBlank()) {
        useInMemoryPgpKeys(signingKey, signingPassword ?: "")
        sign(publishing.publications)
    }
}
