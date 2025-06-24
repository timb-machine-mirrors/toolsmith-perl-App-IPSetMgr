#!/usr/bin/perl
#################################################################
#################################################################

use strict;


#################################################################
#################################################################
##
## class for set
##
## We now use a set object to abstract the database handling
##
## We now use a db per set for the actual entries to avoid
## locking up the primary db. Users of a given set will typically
## be structured to behave sanely given the access/lock patterns
##
##
##
##
##
##
##
##
#################################################################
#################################################################

package App::IPSetMgr::Set;

$App::IPSetMgr::Set::VERSION = '1.0';

use App::IPSetMgr::base;
use base qw(App::IPSetMgr::base);

use DBI;

use File::Basename;

#################################################################
#################################################################
##
## We require that the new be passed the primary db set record
## which will contain the reference info to open the entries
## db for this set

sub
new
{
    my $protoverse = shift;
    my $class      = ref($protoverse) || $protoverse;

    my $self = $class->SUPER::new( shift || {}, @_,
            {
            'setname'   => undef,
            'database'  => undef,

            'setdbh'    => undef,

            '_count_v4' => undef,
            '_count_v6' => undef,

            'consumers' => undef,

            }
            );

    return undef
        if $self->setname !~ m/^[\w_]+$/;

    return $self;
}

#################################################################
#################################################################

sub
preflight_check
{
    my $self = shift;

    my ($setdbh,$identity);

    # just in case it was already set
    $setdbh = $self->setdbh;

    if ( ! $setdbh )
    {
        # by definition, we have a directory already to create these in.
        # Also the parent has ensured a clean database name

        $setdbh = DBI->connect( 'dbi:SQLite:dbname='.  $self->database,
                                '', '',
                                { RaiseError => 0, PrintError => 0, AutoCommit => 1 },
                                );
        if ($setdbh)
        {
            # OK, now we know about it
            $self->setdbh( $setdbh );

            # For sanity we store a single identity record in this db.
            $setdbh->do( 'create table if not exists identity( setname text unique not null);' );
            $self->db_warn;

            # Check we have an identity record, and that it matches

            my $identity = $self->setdbh->selectrow_hashref( "select * from identity limit 1", undef );
            if ($identity)
            {
                $self->fail( join( ' ', 'Set',
                            $self->setname,
                            'database file has incorrect identity -',
                            $identity->{'setname'},
                            "\n",
                        ) )
                    if $self->setname ne $identity->{'setname'};
            }
            else
            {
                # New db, store the identity
                $setdbh->do( 'insert into identity( setname ) values( ? )', undef, $self->setname );
                $self->db_warn( 'Unable to insert identity record for set - '. $self->setname, 1 );
            }

            $setdbh->do( 'create table if not exists ip_entries(
                ip_addr text not null,
                ip_orig text,
                ip_family text,
                ip_src text,
                ip_comment text,
                last_hit integer
                );' );

            $self->db_warn;
            $setdbh->do( 'create unique index if not exists ip_addr_idx on ip_entries( ip_addr );' );
            $self->db_warn;
            $setdbh->do( 'create unique index if not exists ip_orig_idx on ip_entries( ip_orig );' );
            $self->db_warn;
            $setdbh->do( 'create index if not exists src_idx on ip_entries( ip_src );' );
            $self->db_warn;

        }
        else
        {
            $self->fail( 'Unable to open set database '. $self->database. ' - '. $DBI::errstr );
        }
    }
    else
    {
        # Already got setdbh ?
        $self->fail( 'db already connected during preflight - '. $self->Dump );
    }
    return $setdbh;
}


#################################################################
#################################################################
##
## mgmt


sub
db_warn
{
    my $self = shift;
    if ( $self->setdbh->errstr )
    {
        print STDERR "DB: ", ($_[0] || ''), $self->setdbh->errstr, "\n";
        $self->fail if $_[1];
    }
}


#################################################################
#################################################################
##
## properties and maintenance subs

sub
_regen_counts
{
    my $self = shift;

    my $row = $self->setdbh->selectall_hashref( "select ip_family,count(*) as count from ip_entries group by ip_family",
                  'ip_family', undef );
    $self->db_warn;

    $self->_count_v4( $row->{'4'}->{'count'} );
    $self->_count_v6( $row->{'6'}->{'count'} );

    return;
}

sub
flush_counts
{
    my $self = shift;
    $self->_count_v4( undef );
    $self->_count_v6( undef );
}

sub
count_v4
{
    my $self = shift;
    $self->_regen_counts
        if ! defined $self->_count_v4;
    return $self->_count_v4;
}

sub
count_v6
{
    my $self = shift;
    $self->_regen_counts
        if ! defined $self->_count_v6;
    return $self->_count_v6;
}


#################################################################
#################################################################
##
## mgmt

sub
__pure_ip_family
{
    my $ip = shift;

    my $l = ref($ip) ? $ip : App::IPSetMgr::Util::IP->new( $ip );

    print STDERR "IP: $ip - $l\n"
        if ! $l;

    return ( $l->ip, $l->broadcast, $l->family );
}

sub
find_ip
{
    my $self = shift;
    my $pure = shift;

    my $rv = $self->setdbh->selectrow_hashref( "select from ip_entries where ip_addr = ?", undef, $pure );
    $self->db_warn( "Unable to find_ip( ". $self->setname. ", $pure ) ", 1 );

    return $rv;
}

sub
find_ip_by_addr
{
    my $self = shift;
    my $ip = shift;

    my ($t, $pure, $family) = __pure_ip_family( $ip );

    return $self->find_ip( $pure );
}

sub
flush_set
{
    my $self = shift;

    $self->setdbh->do( "delete from ip_entries" );
    $self->db_warn( "Unable to flush_set( ". $self->setname. " ) ", 1 );

    return 1;
}

sub
flush_set_source
{
    my $self = shift;
    my $src = shift;

    $self->setdbh->do( "delete from ip_entries where ip_src = ?", undef, $src );
    $self->db_warn( "Unable to flush_set_source( ". $self->setname. ", $src ) ", 1 );

    return 1;
}


sub
delete_entry_by_orig_ip
{
    my $self = shift;
    my $ip = shift;

    $self->setdbh->do( "delete from ip_entries where ip_orig = ?", undef, $ip );
    $self->db_warn( "Unable to delete ip_entries( ". $self->setname. ", $ip ) ", 1 );

    return;
}

sub
DeleteIPEntries
{
    my $self = shift;

    my ($ip,$pure,$family);

    foreach my $ip( @_ )
    {
        next if ! $ip;
        ($ip, $pure, $family) = __pure_ip_family( $ip );
        $self->delete_entry_by_orig_ip( $pure );
    }

    return 1;
}

sub
AddIPEntries
{
    my $self = shift;
    my $comment = shift || '';
    my $src = shift || '';

    my ($ip,$pure,$family);

    foreach my $ip( @_ )
    {
        ($ip, $pure, $family) = __pure_ip_family( $ip );

        $self->setdbh->do( "insert into ip_entries( ip_addr, ip_orig, ip_family, ip_src, ip_comment)
                        values(?,?,?,?,?) on conflict (ip_addr) do nothing", undef,
                    $pure, $ip, $family, $src, $comment );

        $self->db_warn( "Unable to insert ip_entries( ". $self->setname. ", $pure ) ", 1 );
    }

    return 1;
}

sub
counts_by_family
{
    my $self = shift;

    my ($row,$rv);

    $row = $self->setdbh->selectall_hashref( "select ip_family,count(*) as count from ip_entries group by ip_family",
                  'ip_family', undef );
    $self->db_warn;
    $rv = {
            '4'     => $row->{'4'}->{'count'},
            '6'     => $row->{'6'}->{'count'},
        };

    return $rv;
}


sub
_fetch_ip_entries
{
    my $self = shift;
    my $family = shift;
    my $offset = shift;

    my $t0 = $self->newtimer;
    #my $rows = $self->setdbh->selectall_arrayref(
    #    "SELECT ip_orig from ip_entries where queue = ? and ip_family = ? order by ip_addr limit 1000 offset ?",
    #    { Slice => {} }, $queue, $family, $offset );
    my ($rows);

    if ($offset)
    {
        return undef;
    }

    $rows = $self->setdbh->selectall_arrayref(
        "SELECT ip_orig from ip_entries where ip_family = ?",
        { Slice => {} }, $family );
    my $elapsed = $t0->elapsed;
    print STDERR "_fetch_queue_ip_entries: offset: $offset  rows: ", scalar(@$rows), " in $elapsed\n";
    $self->db_warn;
    return scalar(@$rows) ? $rows : undef;
}

sub
_apply_queue_family
{
    my $self = shift;
    my $queue = shift;
    my $family = shift;
    my $applyto = shift;

    my ( $sth, $rv, $cnt, $offset, $row, $rows );

    # not got an efficient cursor-like limit/offset
    # syntax worked out yet.
    # will keep this code in preparation, but for
    # now we let the fetch routine grab everything
    # at once, and then nothing.
    $offset = 0;

    while( ( $rows = $self->_fetch_queue_ip_entries( $queue->{'queue'}, $family, $offset ) ) )
    {
        $offset += scalar( @$rows );
        my $t0 = $self->newtimer;
        while( ( $row = shift(@$rows) ) )
        {
            $applyto->apply( $row->{'ip_orig'} );
        };
        my $elapsed = $t0->elapsed;
        print STDERR "Applied in $elapsed\n";
    };
    print STDERR "Return\n";

    return;
}

sub
add_consumer
{
    my $self = shift;
    $self->consumers([])
        if ! $self->consumers;
    push @{$self->consumers}, @_;
}

sub
fetch_set_consumers
{
    my $self = shift;
    $self->add_consumers( $self->main->fetch_set_consumers( $self ) );
}

sub
apply_set
{
    my $self = shift;

    my ($consumers,$consumer,$counts,$fetch);

    # Who wants to know ?
    $consumers = $self->consumers || $self->fetch_set_consumers;

    # nothing to do ?
    if ( ! scalar( @$consumers ) )
    {
        $self->print( "Set ". $self->setname. " has no consumers\n" )
            if $self->verbose;
        return 0;
    }

    # Get details
    $counts = $self->counts_by_family;
    foreach $consumer( $consumers )
    {
        # let them know what to look forward to
        #
        $consumer->current_sizes( $counts );
    }
    foreach $consumer( $consumers )
    {
        $consumer->prepare_load();
    }

    $fetch = $self->_fetch_ip_entries( '4', 0 );
    foreach $consumer( $consumers )
    {
        $consumer->load_entries( '4', $fetch );
    }
    $fetch = $self->_fetch_ip_entries( '6', 0 );
    foreach $consumer( $consumers )
    {
        $consumer->load_entries( '6', $fetch );
    }

    # 
    foreach $consumer( $consumers )
    {
        $consumer->complete_load();
    }

}


#################################################################
#################################################################

1;

#################################################################
## vi: sw=4 et
#################################################################
